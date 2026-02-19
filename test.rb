require_relative "claude"

PASS = "\e[32mPASS\e[0m"
FAIL = "\e[31mFAIL\e[0m"
failures = 0

def assert(description, condition)
  if condition
    puts "  #{PASS} #{description}"
  else
    puts "  #{FAIL} #{description}"
    1
  end
end

# --- Test 1: Create a haiku file ---
puts "\n\e[1mTest 1: Create a haiku file\e[0m"
File.delete("docs/haiku.md") if File.exist?("docs/haiku.md")

_msgs, output = agent_run("Create a file called docs/haiku.md containing a haiku about coding. Just the haiku, nothing else.")
puts "  Agent said: #{output[0..100]}"

failures += assert("docs/haiku.md exists", File.exist?("docs/haiku.md")).to_i
content = File.read("docs/haiku.md") rescue ""
failures += assert("file is non-empty", content.strip.length > 0).to_i
failures += assert("file has 3 lines (haiku)", content.strip.lines.count == 3).to_i
puts "  Content:\n#{content.lines.map { |l| "    #{l}" }.join}"

# --- Test 2: Fetch trustedhealth.com and write summary ---
puts "\n\e[1mTest 2: Fetch trustedhealth.com and write a summary\e[0m"
File.delete("docs/trustedhealth.md") if File.exist?("docs/trustedhealth.md")

_msgs, output = agent_run(
  "Fetch https://www.trustedhealth.com using web_fetch, then create docs/trustedhealth.md with a single paragraph summary of what the site is about. Just the paragraph, no title or heading."
)
puts "  Agent said: #{output[0..200]}"

failures += assert("docs/trustedhealth.md exists", File.exist?("docs/trustedhealth.md")).to_i
content = File.read("docs/trustedhealth.md") rescue ""
failures += assert("file is non-empty", content.strip.length > 0).to_i
failures += assert("content is at least 50 chars (real paragraph)", content.strip.length >= 50).to_i
puts "  Content:\n    #{content.strip[0..300]}"

# --- Summary ---
puts "\n#{"—" * 40}"
if failures == 0
  puts "\e[32mAll tests passed!\e[0m"
else
  puts "\e[31m#{failures} assertion(s) failed\e[0m"
  exit 1
end
