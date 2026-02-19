require "anthropic"
require "shellwords"
require "json"
$stdout.sync = true

File.foreach(".env") { |l| k, v = l.strip.split("=", 2); ENV[k] = v if k && v } rescue nil
CLIENT = Anthropic::Client.new # reads ANTHROPIC_API_KEY from env
MODEL = "claude-sonnet-4-6"
SYSTEM = "You are a CLI coding assistant. Use the provided tools to help the user with file operations. Be concise."
SPINNER = %w[⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏]

TOOL_DEFS = [
  { name: "read_file", description: "Read a file's contents",
    input_schema: { type: "object", properties: { path: { type: "string" } }, required: ["path"] },
    label: ->(a) { "Reading #{a["path"]}" } },
  { name: "write_file", description: "Write content to a file",
    input_schema: { type: "object", properties: { path: { type: "string" }, content: { type: "string" } }, required: ["path", "content"] },
    label: ->(a) { "Writing #{a["path"]}" } },
  { name: "edit_file", description: "Replace old_str with new_str in a file",
    input_schema: { type: "object", properties: { path: { type: "string" }, old_str: { type: "string" }, new_str: { type: "string" } }, required: ["path", "old_str", "new_str"] },
    label: ->(a) { "Editing #{a["path"]}" } },
  { name: "list_files", description: "List files matching a glob pattern",
    input_schema: { type: "object", properties: { pattern: { type: "string" } }, required: ["pattern"] },
    label: ->(a) { "Listing #{a["pattern"]}" } },
  { name: "search_files", description: "Search file contents with grep -rn",
    input_schema: { type: "object", properties: { pattern: { type: "string" }, path: { type: "string", default: "." } }, required: ["pattern"] },
    label: ->(a) { "Searching for '#{a["pattern"]}'" } },
  { name: "web_fetch", description: "Fetch a URL and return its text content",
    input_schema: { type: "object", properties: { url: { type: "string" } }, required: ["url"] },
    label: ->(a) { "Fetching #{a["url"]}" } },
]
TOOLS = TOOL_DEFS.map { |t| t.slice(:name, :description, :input_schema) }
TOOL_BY_NAME = TOOL_DEFS.to_h { |t| [t[:name], t] }

def with_spinner(label)
  i = 0
  spin = Thread.new { loop { print "\r\e[33m  #{SPINNER[i % SPINNER.size]} #{label}\e[0m  "; i += 1; sleep 0.08 } }
  yield
ensure
  spin.kill
  print "\r\e[2K"
end

def run_tool(name, args)
  case name
  when "read_file"     then File.read(args["path"])
  when "write_file"    then File.write(args["path"], args["content"]); "Wrote #{args["path"]}"
  when "edit_file"
    text = File.read(args["path"])
    raise "old_str not found in #{args["path"]}" unless text.include?(args["old_str"])
    File.write(args["path"], text.gsub(args["old_str"], args["new_str"])); "Edited #{args["path"]}"
  when "list_files"    then Dir.glob(args["pattern"]).join("\n")
  when "search_files"  then `grep -rn #{Shellwords.escape(args["pattern"])} #{Shellwords.escape(args["path"] || ".")}`
  when "web_fetch"     then `curl -sL #{Shellwords.escape(args["url"])} | head -200`
  end
rescue => e
  "Error: #{e.message}"
end

# Run a single prompt through the full agent loop, return [messages, text_output]
def agent_run(prompt, messages: [])
  output = []
  messages << { role: "user", content: prompt }

  loop do
    resp = CLIENT.messages.create(model: MODEL, max_tokens: 4096, system: SYSTEM, tools: TOOLS, messages: messages)

    resp.content.each { |b| output << b.text if b.type.to_s == "text" }

    tool_uses = resp.content.select { |b| b.type.to_s == "tool_use" }

    clean_content = resp.content.map do |b|
      if b.type.to_s == "tool_use"
        { type: "tool_use", id: b.id, name: b.name, input: b.input }
      else
        { type: "text", text: b.text }
      end
    end
    messages << { role: "assistant", content: clean_content }
    break if tool_uses.empty?

    tool_results = tool_uses.map do |tu|
      args = tu.input.transform_keys(&:to_s)
      label = TOOL_BY_NAME.dig(tu.name, :label)&.call(args) || tu.name
      result = run_tool(tu.name, args)
      puts "\e[32m  ✓ #{label}\e[0m"
      preview = result.to_s.lines.first(3).map(&:strip).join(" ")
      puts "\e[90m    #{preview[0..120]}\e[0m" unless preview.empty?
      { type: "tool_result", tool_use_id: tu.id, content: result.to_s }
    end
    messages << { role: "user", content: tool_results }
  end

  [messages, output.join("\n")]
end

def print_context(messages)
  messages.each_with_index do |m, i|
    role = m[:role] || m["role"]
    content = m[:content] || m["content"]
    puts "\e[1m[#{i}] #{role}\e[0m"
    if content.is_a?(Array)
      content.each { |b| puts "  #{b.is_a?(String) ? b : JSON.pretty_generate(b)}" }
    else
      puts "  #{content.to_s[0..200]}"
    end
    puts
  end
end

if __FILE__ == $0
  trap("INT") { puts "\n👋 bye!"; exit }
  welcome_greetings = ['welcome to', 'bonjour', 'hiya buddy', 'howdy', 'greetings', 'wowzee']
  puts "🌞 #{welcome_greetings.sample} \e[1mmini-claude\e[0m — type a request (ctrl-c to quit)"
  messages = []

  loop do
    print "\e[32m> \e[0m"
    input = $stdin.gets&.chomp
    break if input.nil? || input.empty?

    if input == "/context"
      print_context(messages)
      puts "\e[90m#{messages.length} messages in context\e[0m"
      next
    end

    begin
      messages, text = agent_run(input, messages: messages)
      puts text unless text.empty?
    rescue => e
      puts "\e[31mError: #{e.class} — #{e.message}\e[0m"
      messages.pop
    end
  end
end
