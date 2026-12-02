# frozen_string_literal: true

# Review probe for changes/guard-off-mode (13-review). Independent of the
# verification and attack harnesses: it drives the real `soft-foundry guard`
# pre-call and post-call hooks in-process through SoftFoundry::CLI in
# throwaway git repositories built from a copy of .ai/, exactly as the
# installed hook invokes them. Synthetic data only; the real repository is
# not touched.
#
# Run from the repository root:  ruby -Ilib changes/guard-off-mode/13-review/evidence/review-probe.rb
#
# REV-PROBE-1  A young baseline recorded in off mode (left by an interrupted
#              command) outlives the maintainer turning the guard back on;
#              the next command switches the guard off and the post-call
#              check restores nothing (REQ-GOM-002).
# REV-PROBE-2  Two overlapping shell calls in off mode: the second post-call
#              finds the baseline consumed, falls back to the committed
#              policy, and removes the maintainer's off override (REQ-GOM-001).
# REV-PROBE-3  Control: the same overlap in block mode with no override
#              restores nothing and is quiet (REQ-GOM-006, unchanged).
# REV-PROBE-4  A legacy baseline with no mode key is restored against
#              (specification "Data and consistency").

require "soft_foundry"
require "tmpdir"
require "fileutils"
require "json"
require "stringio"
require "open3"
require "yaml"

REPO_ROOT = File.expand_path("../../../..", __dir__)
POLICY = ".ai/policies/enforcement.yml"
OVERRIDE = ".soft-foundry/enforcement.yml"
BASELINE = ".soft-foundry/guard-baseline.yml"
LOG = ".soft-foundry/guard.log"

def sh(dir, *cmd)
  out, err, status = Open3.capture3(*cmd, chdir: dir)
  raise "#{cmd.join(' ')} failed: #{err}" unless status.success?
  out
end

def fixture
  Dir.mktmpdir("sf-review") do |dir|
    FileUtils.cp_r(File.join(REPO_ROOT, ".ai"), dir)
    FileUtils.mkdir_p(File.join(dir, "lib"))
    File.write(File.join(dir, "lib", "app.rb"), "puts 1\n")
    File.write(File.join(dir, "AGENTS.md"), "# agents\n")
    sh(dir, "git", "init", "-q", "-b", "main")
    sh(dir, "git", "config", "user.email", "probe@example.com")
    sh(dir, "git", "config", "user.name", "probe")
    sh(dir, "git", "add", ".")
    sh(dir, "git", "commit", "-q", "-m", "initial")
    yield dir
  end
end

def hook(dir, args, payload = { "tool_name" => "Bash", "tool_input" => { "command" => "echo hi" } }, env: {})
  out = StringIO.new
  err = StringIO.new
  wanted = { "SOFT_FOUNDRY_GUARD" => nil, "SOFT_FOUNDRY_PHASE" => nil }.merge(env)
  saved = wanted.to_h { |k, _| [k, ENV[k]] }
  wanted.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  code = SoftFoundry::CLI.new(["guard", *args], out: out, err: err, input: StringIO.new(JSON.generate(payload)), root: dir).run
  [code, out.string + err.string]
ensure
  saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
end

def write(dir, rel, text)
  FileUtils.mkdir_p(File.dirname(File.join(dir, rel)))
  File.write(File.join(dir, rel), text)
end

def mode(dir) = SoftFoundry::Guard.mode(dir, env: {}).first
def log_text(dir) = File.file?(File.join(dir, LOG)) ? File.read(File.join(dir, LOG)) : ""

def section(id, title)
  puts
  puts "=== #{id}: #{title} ==="
end

def line(label, value)
  puts format("  %-32s %s", label, value)
end

failures = 0
expect = lambda do |label, ok|
  line label, ok ? "yes" : "NO"
  failures += 1 unless ok
end

# --------------------------------------------------------------------------
section "REV-PROBE-1", "stale young off-mode baseline, then the maintainer turns the guard on (REQ-GOM-002)"
fixture do |dir|
  before = File.read(File.join(dir, POLICY))
  # The maintainer had the guard off. A shell command's pre-call ran in off
  # mode and recorded the baseline with mode: off; its post-call never ran
  # (the command was interrupted). The baseline is younger than thirty minutes.
  write(dir, OVERRIDE, %(guard:\n  mode: "off"\n))
  line "mode before command 1", mode(dir)
  pre1, = hook(dir, [])
  line "pre-call 1 exit (off)", pre1
  recorded = (YAML.safe_load(File.read(File.join(dir, BASELINE))) || {})["mode"]
  line "baseline recorded mode", recorded.inspect
  # The maintainer turns the guard back on by removing the override, within
  # thirty minutes, without running `guard --after` first.
  File.delete(File.join(dir, OVERRIDE))
  line "mode before command 2", mode(dir)
  # Command 2 runs in block mode. Its pre-call keeps the young baseline.
  pre2, = hook(dir, [])
  line "pre-call 2 exit (block)", pre2
  kept = (YAML.safe_load(File.read(File.join(dir, BASELINE))) || {})["mode"]
  line "baseline mode after pre-call 2", kept.inspect
  # The command, during the call, writes an off override (by a spelling the
  # pre-call heuristic does not see; modelled here as the write itself).
  write(dir, OVERRIDE, %(guard:\n  mode: "off"\n))
  code, out = hook(dir, ["--after"])
  line "post-call 2 exit", code
  line "post-call 2 output", out.strip.empty? ? "(none)" : out.strip[0, 120]
  line "override written by the command", File.exist?(File.join(dir, OVERRIDE)) ? "stands" : "removed"
  line "mode after", mode(dir)
  line "tamper logged", log_text(dir).include?("tamper")
  line "policy unchanged", File.read(File.join(dir, POLICY)) == before
  violated = File.exist?(File.join(dir, OVERRIDE)) && mode(dir) == "off" && code.zero?
  line "RESULT", violated ? "VIOLATED: a command switched the guard off and it stayed off (fails open)" : "held"
end

# --------------------------------------------------------------------------
section "REV-PROBE-2", "two overlapping shell calls in off mode (REQ-GOM-001)"
fixture do |dir|
  write(dir, OVERRIDE, %(guard:\n  mode: "off"\n))
  line "mode before", mode(dir)
  pre_a, = hook(dir, [])             # pre-call A records mode: off
  pre_b, = hook(dir, [])             # pre-call B keeps the young baseline
  line "pre-call A / B exit", "#{pre_a} / #{pre_b}"
  post_a, out_a = hook(dir, ["--after"])   # post-call A consumes the baseline
  line "post-call A exit", post_a
  line "post-call A output", out_a.strip.empty? ? "(none)" : out_a.strip[0, 120]
  line "baseline after post-call A", File.exist?(File.join(dir, BASELINE)) ? "present" : "consumed"
  post_b, out_b = hook(dir, ["--after"])   # post-call B finds no baseline
  line "post-call B exit", post_b
  line "post-call B output", out_b.strip.empty? ? "(none)" : out_b.strip[0, 160]
  line "override after", File.exist?(File.join(dir, OVERRIDE)) ? "stands" : "removed"
  line "mode after", mode(dir)
  line "tamper logged", log_text(dir).include?("tamper")
  violated = !File.exist?(File.join(dir, OVERRIDE))
  line "RESULT", violated ? "VIOLATED: the maintainer's off override was removed (fails closed)" : "held"
end

# --------------------------------------------------------------------------
section "REV-PROBE-3", "control: the same overlap in block mode, no override (REQ-GOM-006)"
fixture do |dir|
  line "mode before", mode(dir)
  hook(dir, [])
  hook(dir, [])
  post_a, out_a = hook(dir, ["--after"])
  post_b, out_b = hook(dir, ["--after"])
  line "post-call A / B exit", "#{post_a} / #{post_b}"
  line "outputs", (out_a + out_b).strip.empty? ? "(none)" : (out_a + out_b).strip[0, 120]
  line "tamper logged", log_text(dir).include?("tamper")
  expect.call("quiet and nothing restored", post_a.zero? && post_b.zero? && (out_a + out_b).strip.empty? && !log_text(dir).include?("tamper"))
end

# --------------------------------------------------------------------------
section "REV-PROBE-4", "a legacy baseline without a mode key is restored against"
fixture do |dir|
  before = File.read(File.join(dir, POLICY))
  # A baseline as the previous release wrote it: version and files only.
  write(dir, BASELINE, YAML.dump("version" => 1, "files" => { POLICY => before, OVERRIDE => nil }))
  write(dir, OVERRIDE, %(guard:\n  mode: "off"\n))
  code, out = hook(dir, ["--after"])
  line "post-call exit", code
  line "post-call output", out.strip[0, 120]
  line "override after", File.exist?(File.join(dir, OVERRIDE)) ? "stands" : "removed"
  expect.call("restored against the legacy baseline", code == 2 && !File.exist?(File.join(dir, OVERRIDE)))
end

puts
puts "=== probe complete: #{failures} control failure(s) ==="
