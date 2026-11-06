require "test_helper"
require "rake"

class OrganizationsRakeTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("organizations:corporate")
    @organization = organizations(:one)
    @organization.update!(plan: "personal", trial_ends_at: 1.day.ago)
  end

  def run_task(name, *args)
    Rake::Task[name].reenable
    capture_io { Rake::Task[name].invoke(*args) }.first
  end

  test "法人プランに切り替え、個人プランに戻せる" do
    output = run_task("organizations:corporate", @organization.id.to_s)
    assert @organization.reload.corporate?
    assert_match "法人プランに切り替えました", output
    assert_match "会社1", output

    output = run_task("organizations:personal", @organization.id.to_s)
    assert @organization.reload.personal?
    assert_match "個人プランに戻しました", output
    assert_match "上限より多い", output
  end

  test "個人プランのカードの支払いが続いていれば、Stripe での解約を促す" do
    @organization.update!(subscription_status: "active")
    assert_match "Stripe のダッシュボード", run_task("organizations:corporate", @organization.id.to_s)
  end
end
