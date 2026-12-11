# frozen_string_literal: true

#
# test_rake_security.rb:: `rake security` must not crash when semgrep is missing.
#
# The security task called `return` from inside its Rake task block, which
# raises LocalJumpError once bundler-audit has run. On a machine without
# semgrep the task is supposed to warn and stop instead.
#
require 'test/unit'
require 'open3'
require 'rbconfig'
require 'tmpdir'

class TestRakeSecurityTask < Test::Unit::TestCase
  ROOT = File.expand_path('..', __dir__)

  # The task is loaded and invoked in a child process so this test does not
  # leave the Rake application or the task state changed for other tests.
  SCRIPT = <<~'RUBY'
    require 'rake'
    require 'bundler'
    Rake.application.init('rake', [])
    load File.join(Dir.pwd, 'Rakefile')
    Rake::Task['security'].invoke
  RUBY

  def test_security_task_skips_semgrep_when_missing
    Dir.mktmpdir do |dir|
      # A stand-in for `bundle`: the real bundler-audit needs the network.
      fake = File.join(dir, 'bundle')
      File.write(fake, "#!/bin/sh\nexit 0\n")
      File.chmod(0o755, fake)

      env = { 'PATH' => "#{dir}#{File::PATH_SEPARATOR}#{File.dirname(RbConfig.ruby)}" }
      output, status = Open3.capture2e(env, RbConfig.ruby, '-e', SCRIPT, chdir: ROOT)

      assert_true status.success?,
                  "rake security should exit cleanly without semgrep, but exited " \
                  "#{status.exitstatus}:\n#{output}"
      assert_match(/semgrep not found/, output)
    end
  end
end
