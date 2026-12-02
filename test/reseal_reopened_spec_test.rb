# frozen_string_literal: true

require_relative "lifecycle_fixture"

# A reopened specification can be re-recorded with `phase seal` (change
# reseal-reopened-spec). The lock is the newest seal commit of specify; the
# gate ran before that commit was made, so a re-recorded specification was
# compared with the old lock and the seal that would move the lock was
# refused. A reopening of specify since the lock is the recorded requirement
# change: it lets the next seal through, and that seal becomes the new lock.
class ResealReopenedSpecTest < Minitest::Test
  include LifecycleFixture

  def lock_check(dir, record)
    SoftFoundry::Gate.new(record, git: SoftFoundry::Git.new(dir)).evaluate("specify").checks.find { |c| c.name == "specification locked" }
  end

  def edit_requirements(record, text)
    path = File.join(record.phase_dir(record.control_plane.phase("specify")), "requirements.yml")
    File.write(path, text)
  end

  def with_sealed_spec
    with_lifecycle_record(complete: %w[intake discover], current_phase: "specify") do |dir, record|
      complete_phase!(record, "specify", sha: head(dir))
      code, out, err = run_cli(dir, "phase", "seal", "specify")
      assert_equal 0, code, out + err
      yield dir, record
    end
  end

  def test_a_reopened_specification_reseals_and_the_new_seal_is_the_lock
    with_sealed_spec do |dir, record|
      first = head(dir)
      code, out, err = run_cli(dir, "phase", "reopen", "specify", "--reason", "owner changed a requirement")
      assert_equal 0, code, out + err
      edit_requirements(record, "requirements:\n  - id: REQ-001\n    statement: changed\n")
      complete_phase!(record, "specify", sha: head(dir))
      assert_includes [:pass, :warn], lock_check(dir, record).outcome, lock_check(dir, record).detail

      code, out, err = run_cli(dir, "phase", "seal", "specify")
      assert_equal 0, code, out + err
      refute_equal first, head(dir)
      check = lock_check(dir, record)
      assert_equal :pass, check.outcome, check.detail
      assert_includes check.detail, head(dir)[0, 12], "the re-seal is the new lock"

      edit_requirements(record, "requirements:\n  - id: REQ-001\n    statement: changed again without a reopening\n")
      assert_equal :fail, lock_check(dir, record).outcome, "after the re-seal the lock holds again"
    end
  end

  def test_an_edit_without_a_reopening_still_fails_the_lock
    with_sealed_spec do |dir, record|
      edit_requirements(record, "requirements:\n  - id: REQ-001\n    statement: quietly changed\n")
      check = lock_check(dir, record)
      assert_equal :fail, check.outcome
      assert_includes check.detail, "recorded requirement change"
    end
  end

  def test_a_reopening_of_a_later_phase_does_not_unlock_the_specification
    with_sealed_spec do |dir, record|
      %w[threat_model plan].each { |p| complete_phase!(record, p, sha: head(dir)) }
      commit_all(dir, "later phases")
      code, out, err = run_cli(dir, "phase", "reopen", "plan", "--reason", "redo the plan")
      assert_equal 0, code, out + err
      edit_requirements(record, "requirements:\n  - id: REQ-001\n    statement: changed under a plan reopening\n")
      assert_equal :fail, lock_check(dir, record).outcome
    end
  end
end
