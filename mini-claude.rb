# --- Setup: load libraries and configure the AI client ---

require "anthropic"
require "shellwords"
$stdout.sync = true

# Load the API key from a local .env file (like a secret password for the AI)
File.foreach(".env") { |l| k, v = l.strip.split("=", 2); ENV[k] = v if k && v } rescue nil
CLIENT = Anthropic::Client.new
MODEL  = "claude-sonnet-4-6"
SYSTEM = "You are a CLI coding assistant. Use the provided tools to help the user. Be concise."
SPINNER = %w[⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏]
WELCOME_MESSAGES = ['welcome to', 'bonjour', 'hiya buddy', 'howdy', 'greetings', 'wowzee']

# Show an animated spinner while waiting for something slow (like the AI thinking)
def with_spinner(label)
  i = 0
  spin = Thread.new { loop { print "\r\e[33m  #{SPINNER[i % SPINNER.size]} #{label}\e[0m  "; i += 1; sleep 0.08 } }
  yield
ensure
  spin.kill
  print "\r\e[2K"
end

# --- Tool definitions: these describe what actions the AI is allowed to take ---
# Each tool has a name, a description, and a list of required inputs.
# The AI reads these descriptions to decide which tool to use for a given task.

TOOLS = [
  { name: "read_file", description: "Read a file's contents",
    input_schema: { type: "object", properties: { path: { type: "string" } }, required: ["path"] } },
  { name: "write_file", description: "Write content to a file",
    input_schema: { type: "object", properties: { path: { type: "string" }, content: { type: "string" } }, required: ["path", "content"] } },
  { name: "edit_file", description: "Replace old_str with new_str in a file",
    input_schema: { type: "object", properties: { path: { type: "string" }, old_str: { type: "string" }, new_str: { type: "string" } }, required: ["path", "old_str", "new_str"] } },
  { name: "list_files", description: "List files matching a glob pattern",
    input_schema: { type: "object", properties: { pattern: { type: "string" } }, required: ["pattern"] } },
  { name: "search_files", description: "Search file contents with grep",
    input_schema: { type: "object", properties: { pattern: { type: "string" }, path: { type: "string", default: "." } }, required: ["pattern"] } },
  { name: "web_fetch", description: "Fetch a URL and return text",
    input_schema: { type: "object", properties: { url: { type: "string" } }, required: ["url"] } },
]

# --- Tool runner: this is the code that actually performs each action ---
# When the AI asks to use a tool, this function does the real work on your computer.

def run_tool(name, args)
  case name
  when "read_file"    then File.read(args["path"])
  when "write_file"   then File.write(args["path"], args["content"]); "Wrote #{args["path"]}"
  when "edit_file"
    text = File.read(args["path"])
    raise "old_str not found" unless text.include?(args["old_str"])
    File.write(args["path"], text.gsub(args["old_str"], args["new_str"])); "Edited #{args["path"]}"
  when "list_files"   then Dir.glob(args["pattern"]).join("\n")
  when "search_files" then `grep -rn #{Shellwords.escape(args["pattern"])} #{Shellwords.escape(args["path"] || ".")}`
  when "web_fetch"    then `curl -sL #{Shellwords.escape(args["url"])} | head -200`
  end
rescue => e
  "Error: #{e.message}"
end

# Turn "read_file" into a friendly status like "read file README.md"
def tool_label(name, args)
  subject = args["path"] || args["pattern"] || args["url"]
  "#{name.tr('_', ' ')} #{subject}"
end

# --- Agent loop: send a prompt to the AI, let it work until it's done ---
# This is the core of the program. It works like a conversation:
#   1. We send the user's question to the AI
#   2. The AI either replies with text, or asks to use a tool
#   3. If it asked for a tool, we run it and send the result back to the AI
#   4. Repeat steps 2-3 until the AI is done and just replies with text

def agent_run(prompt, messages: [])
  messages << { role: "user", content: prompt }

  loop do
    # Step 2: Ask the AI for a response (show a spinner while we wait)
    resp = with_spinner("thinking...") do
      CLIENT.messages.create(model: MODEL, max_tokens: 4096, system: SYSTEM, tools: TOOLS, messages: messages)
    end

    # Go through everything the AI said — print any text, note any tool requests
    assistant_content = resp.content.map do |block|
      if block.type.to_s == "text"
        puts block.text # If text, print it
        { type: "text", text: block.text }
      else
        { type: "tool_use", id: block.id, name: block.name, input: block.input }
      end
    end
    messages << { role: "assistant", content: assistant_content }

    # If the AI didn't ask for any tools, it's done — stop the loop
    tool_uses = resp.content.select { |b| b.type.to_s == "tool_use" }
    break if tool_uses.empty?

    # Step 3: Run each tool the AI requested and collect the results
    tool_results = tool_uses.map do |tu|
      args   = tu.input.transform_keys(&:to_s)
      result = run_tool(tu.name, args)
      puts "\e[32m  ✓ #{tool_label(tu.name, args)}\e[0m"
      { type: "tool_result", tool_use_id: tu.id, content: result.to_s }
    end

    # Send the tool results back to the AI so it can continue (back to step 2)
    messages << { role: "user", content: tool_results }
  end

  messages
end

# --- Core program loop (what gets executed when the program is run) ---

if __FILE__ == $0
  trap("INT") { puts "\n👋 bye!"; exit }
  puts "🌞 #{WELCOME_MESSAGES.sample} \e[1mmini-claude\e[0m — type a request (ctrl-c to quit)"
  messages = []

  loop do
    print "\e[32m> \e[0m"
    input = $stdin.gets&.chomp
    break if input.nil? || input.empty?

    # Special command: show the conversation history so far
    if input == "/context"
      messages.each_with_index { |m, i| puts "[#{i}] #{m[:role]}: #{m[:content].to_s[0..100]}" }
      next
    end

    # Send the user's input to the agent loop and keep the updated conversation
    begin
      messages = agent_run(input, messages: messages)
    rescue => e
      puts "\e[31mError: #{e.message}\e[0m"
      messages.pop
    end
  end
end
