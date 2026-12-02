# frozen_string_literal: true

require_relative "test_helper"

# changes/guard-off-mode: the post-call restore respects a mode that was
# off before the shell command (REQ-GOM-001) without letting a command turn
# the guard off (REQ-GOM-002); both hooks act on the repository's top level
# from any directory (REQ-GOM-003); a tamper line only for a real restore
# (REQ-GOM-004).
class GuardOffModeTest < Minitest::Test
  include FoundryFixture

  POLICY = ".ai/policies/enforcement.yml"
  OVERRIDE = ".soft-foundry/enforcement.yml"

  def hook(dir, args, payload = { "tool_name" => "Bash", "tool_input" => { "command" => "echo hi" } }, env: {})
    out = StringIO.new
    err = StringIO.new
    code = nil
    with_env({ "SOFT_FOUNDRY_GUARD" => nil }.merge(env)) do
      code = SoftFoundry::CLI.new(["guard", *args], out: out, err: err, input: StringIO.new(JSON.generate(payload)), root: dir).run
    end
    [code, out.string + err.string]
  end

  def write(dir, rel, text)
    FileUtils.mkdir_p(File.dirname(File.join(dir, rel)))
    File.write(File.join(dir, rel), text)
  end

  def log_text(dir)
    path = File.join(dir, ".soft-foundry/guard.log")
    File.file?(path) ? SoftFoundry.read_text(path) : ""
  end

  # AC-GOM-001
  def test_an_off_override_survives_a_shell_command
    with_fixture_repo do |dir|
      write(dir, OVERRIDE, "guard:\n  mode: \"off\"\n")
      assert_equal "off", SoftFoundry::Guard.mode(dir, env: {}).first
      assert_equal 0, hook(dir, []).first
      code, out = hook(dir, ["--after"])
      assert_equal 0, code, out
      assert_empty out
      assert File.exist?(File.join(dir, OVERRIDE)), "the maintainer's override stands"
      assert_equal "off", SoftFoundry::Guard.mode(dir, env: {}).first
      refute_includes log_text(dir), "tamper"
    end
  end

  # AC-GOM-002
  def test_the_off_environment_variable_leaves_an_uncommitted_policy_edit_alone
    with_fixture_repo do |dir|
      policy = File.join(dir, POLICY)
      edited = SoftFoundry.read_text(policy).sub("# Runtime enforcement", "# Edited by the maintainer.\n# Runtime enforcement")
      File.write(policy, edited)
      write(dir, OVERRIDE, "guard:\n  mode: \"warn\"\n")
      env = { "SOFT_FOUNDRY_GUARD" => "off" }
      assert_equal 0, hook(dir, [], env: env).first
      code, out = hook(dir, ["--after"], env: env)
      assert_equal 0, code, out
      assert_empty out
      assert_equal edited, SoftFoundry.read_text(policy)
      assert File.exist?(File.join(dir, OVERRIDE))
    end
  end

  # AC-GOM-003
  def test_a_command_that_switches_the_guard_off_is_still_restored
    with_fixture_repo do |dir|
      before = SoftFoundry.read_text(File.join(dir, POLICY))
      assert_equal 0, hook(dir, []).first
      write(dir, OVERRIDE, "guard:\n  mode: \"off\"\n")
      File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: \"off\""))
      code, out = hook(dir, ["--after"])
      assert_equal 2, code, out
      assert_includes out, "✗ fail guard:"
      assert_includes out, "restored"
      refute File.exist?(File.join(dir, OVERRIDE))
      assert_equal before, SoftFoundry.read_text(File.join(dir, POLICY))
      assert_equal "block", SoftFoundry::Guard.mode(dir, env: {}).first
      assert_includes log_text(dir), "tamper"
    end
  end

  # AC-GOM-004
  def test_both_hooks_act_on_the_top_level_from_a_subdirectory
    with_fixture_repo do |dir|
      sh(dir, "git", "checkout", "-qb", "change/s1")
      cli(dir, "change", "new", "s1")
      meta = File.join(dir, "changes/s1/metadata.yml")
      File.write(meta, SoftFoundry.read_text(meta).sub(/^status: intake.*$/, "status: in_progress").sub(/^current_phase: intake.*$/, "current_phase: implement"))
      commit_all(dir, "record")
      sub = File.join(dir, "lib")

      code, out = hook(sub, [], { "tool_name" => "Edit", "tool_input" => { "file_path" => File.join(dir, ".ai/rules/ruby.md") } })
      assert_equal 2, code, "the implementation skill may not write .ai/rules from a subdirectory either"
      assert_includes out, "deny_write"

      before = SoftFoundry.read_text(File.join(dir, POLICY))
      assert_equal 0, hook(sub, []).first
      File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn"))
      code, = hook(sub, ["--after"])
      assert_equal 2, code
      assert_equal before, SoftFoundry.read_text(File.join(dir, POLICY)), "the top-level policy is restored"
      refute File.exist?(File.join(sub, ".ai")), "nothing is written under the subdirectory"
      refute File.exist?(File.join(sub, ".soft-foundry"))
    end
  end

  # AC-GOM-005
  def test_nothing_to_restore_writes_no_tamper_line
    with_fixture_repo do |dir|
      code, out = hook(dir, ["--after"])
      assert_equal 0, code
      assert_empty out
      refute_includes log_text(dir), "tamper"
    end
  end
end
