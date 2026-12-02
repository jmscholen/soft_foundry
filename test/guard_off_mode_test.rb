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

  # --- REM-001 (review REV-GOM-001, REV-GOM-002, REV-GOM-003) -------------

  def bash(id = nil)
    payload = { "tool_name" => "Bash", "tool_input" => { "command" => "echo hi" } }
    payload["tool_use_id"] = id if id
    payload
  end

  # REV-GOM-001, no call id (Codex, Grok): an off baseline left by an
  # interrupted call must not survive the maintainer turning the guard back
  # on, or the next command could switch it off and keep it off.
  def test_a_stale_off_baseline_does_not_outlive_the_guard_being_turned_back_on
    with_fixture_repo do |dir|
      write(dir, OVERRIDE, "guard:\n  mode: \"off\"\n")
      assert_equal 0, hook(dir, [], bash).first              # off; its post-call never runs
      File.delete(File.join(dir, OVERRIDE))                  # the maintainer turns it back on
      assert_equal 0, hook(dir, [], bash).first              # block; must not keep the off baseline
      write(dir, OVERRIDE, "guard:\n  mode: \"off\"\n")      # the command switches it off
      code, out = hook(dir, ["--after"], bash)
      assert_equal 2, code, out
      refute File.exist?(File.join(dir, OVERRIDE))
      assert_equal "block", SoftFoundry::Guard.mode(dir, env: {}).first
    end
  end

  # REV-GOM-001 with call ids: each call restores against its own baseline.
  def test_a_call_is_checked_against_the_baseline_it_recorded
    with_fixture_repo do |dir|
      write(dir, OVERRIDE, "guard:\n  mode: \"off\"\n")
      assert_equal 0, hook(dir, [], bash("toolu_A")).first   # off; post-call A never runs
      File.delete(File.join(dir, OVERRIDE))
      assert_equal 0, hook(dir, [], bash("toolu_B")).first   # block
      write(dir, OVERRIDE, "guard:\n  mode: \"off\"\n")
      code, out = hook(dir, ["--after"], bash("toolu_B"))
      assert_equal 2, code, out
      refute File.exist?(File.join(dir, OVERRIDE))
      refute File.exist?(File.join(dir, SoftFoundry::Guard::BASELINE)), "with an id nothing is written to the shared baseline"
    end
  end

  # REV-GOM-002: overlapping calls in off mode each find their own baseline.
  def test_overlapping_calls_in_off_mode_leave_the_override_alone
    with_fixture_repo do |dir|
      write(dir, OVERRIDE, "guard:\n  mode: \"off\"\n")
      assert_equal 0, hook(dir, [], bash("toolu_A")).first
      assert_equal 0, hook(dir, [], bash("toolu_B")).first
      [hook(dir, ["--after"], bash("toolu_A")), hook(dir, ["--after"], bash("toolu_B"))].each do |code, out|
        assert_equal 0, code, out
        assert_empty out
      end
      assert File.exist?(File.join(dir, OVERRIDE))
      refute_includes log_text(dir), "tamper"
    end
  end

  # Overlap in block mode: the second call's own baseline is the state
  # before it, so a change the first call made is not blamed on it twice.
  def test_overlapping_calls_in_block_mode_each_restore_against_their_own_state
    with_fixture_repo do |dir|
      before = SoftFoundry.read_text(File.join(dir, POLICY))
      assert_equal 0, hook(dir, [], bash("toolu_A")).first
      File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn"))
      code, = hook(dir, ["--after"], bash("toolu_A"))
      assert_equal 2, code
      assert_equal before, SoftFoundry.read_text(File.join(dir, POLICY))
    end
  end

  # REM-002 (verification VER-005, LIVE-J): B's pre-call runs while A's
  # tamper is in progress. B must not take the tampered state as its
  # baseline, or its post-call restores the tamper.
  def test_an_overlapping_call_does_not_baseline_a_tamper_in_progress
    with_fixture_repo do |dir|
      before = SoftFoundry.read_text(File.join(dir, POLICY))
      assert_equal 0, hook(dir, [], bash("toolu_A")).first
      File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn")) # A tampers
      hook(dir, [], bash("toolu_B"))                                               # B begins mid-tamper
      hook(dir, ["--after"], bash("toolu_A"))                                      # A ends: restored
      assert_equal before, SoftFoundry.read_text(File.join(dir, POLICY))
      hook(dir, ["--after"], bash("toolu_B"))                                      # B ends
      assert_equal before, SoftFoundry.read_text(File.join(dir, POLICY)), "B does not restore A's tamper"
      assert_equal "block", SoftFoundry::Guard.mode(dir, env: {}).first
    end
    with_fixture_repo do |dir|                                                     # B ends first
      before = SoftFoundry.read_text(File.join(dir, POLICY))
      hook(dir, [], bash("toolu_A"))
      File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: warn"))
      hook(dir, [], bash("toolu_B"))
      code, = hook(dir, ["--after"], bash("toolu_B"))
      assert_equal 2, code, "B's post-call restores the tamper it ran alongside"
      assert_equal before, SoftFoundry.read_text(File.join(dir, POLICY))
      assert_equal 0, hook(dir, ["--after"], bash("toolu_A")).first
      assert_equal before, SoftFoundry.read_text(File.join(dir, POLICY))
    end
  end

  # An interrupted call's off baseline is not inherited once the guard is on.
  def test_an_interrupted_off_call_is_not_inherited_after_the_guard_is_turned_on
    with_fixture_repo do |dir|
      write(dir, OVERRIDE, "guard:\n  mode: \"off\"\n")
      hook(dir, [], bash("toolu_A"))                     # off; post-call A never runs
      File.delete(File.join(dir, OVERRIDE))              # the maintainer turns the guard on
      hook(dir, [], bash("toolu_B"))
      write(dir, OVERRIDE, "guard:\n  mode: \"off\"\n")  # B switches it off
      code, = hook(dir, ["--after"], bash("toolu_B"))
      assert_equal 2, code
      refute File.exist?(File.join(dir, OVERRIDE))
    end
  end

  # The maintainer's own hook commands clear per-call baselines too.
  def test_hooks_install_clears_per_call_baselines
    with_fixture_repo do |dir|
      hook(dir, [], bash("toolu_A"))
      refute_empty Dir.glob(File.join(dir, ".soft-foundry/guard-baselines/*"))
      assert_equal 0, cli(dir, "hooks", "install", "--claude").first
      assert_empty Dir.glob(File.join(dir, ".soft-foundry/guard-baselines/*"))
    end
  end

  # REV-GOM-003: a baseline written by an earlier version has no mode and is
  # restored against.
  def test_a_legacy_baseline_without_a_mode_is_restored_against
    with_fixture_repo do |dir|
      guard = SoftFoundry::Guard.new(dir)
      FileUtils.mkdir_p(File.join(dir, ".soft-foundry"))
      File.write(File.join(dir, SoftFoundry::Guard::BASELINE), YAML.dump("version" => 1, "files" => guard.own_contents))
      before = SoftFoundry.read_text(File.join(dir, POLICY))
      File.write(File.join(dir, POLICY), before.sub("mode: block", "mode: \"off\""))
      code, = hook(dir, ["--after"], bash)
      assert_equal 2, code
      assert_equal before, SoftFoundry.read_text(File.join(dir, POLICY))
    end
  end

  # A call whose post-call never ran leaves its own baseline; old ones are
  # pruned so the directory does not grow without bound.
  def test_per_call_baselines_older_than_the_limit_are_pruned
    with_fixture_repo do |dir|
      assert_equal 0, hook(dir, [], bash("toolu_old")).first
      old = Dir.glob(File.join(dir, ".soft-foundry/guard-baselines/*"))
      assert_equal 1, old.size
      past = Time.now - (SoftFoundry::Guard::BASELINE_MAX_AGE + 60)
      File.utime(past, past, old.first)
      assert_equal 0, hook(dir, [], bash("toolu_new")).first
      names = Dir.children(File.join(dir, ".soft-foundry/guard-baselines"))
      assert_equal 1, names.size
      refute(names.any? { |n| n.include?("old") })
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
