require "test_helper"
require "rake"

class UsersRakeTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("users:operator")
  end

  def run_task(name, *args)
    Rake::Task[name].reenable
    capture_io { Rake::Task[name].invoke(*args) }.first
  end

  test "運営者の印を付けて外せる" do
    user = users(:one)
    assert_match "運営者にしました", run_task("users:operator", " One@Example.com ")
    assert user.reload.operator?

    assert_match "外しました", run_task("users:operator_off", "one@example.com")
    refute user.reload.operator?
  end
end
