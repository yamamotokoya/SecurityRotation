require "test_helper"

class OrganizationRecordViewTest < ActiveSupport::TestCase
  setup { @organization = organizations(:one) }

  test "記録を見られる期間は、無料7日・個人365日・お試し中と法人と complimentary は制限なし" do
    @organization.update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: nil)
    assert_equal 7, @organization.record_view_days
    assert_equal Date.current - 6, @organization.record_viewable_since, "今日を含めて7日"

    @organization.update!(subscription_status: "active")
    assert_equal 365, @organization.record_view_days
    assert @organization.record_viewable?(Date.current - 364)
    assert_not @organization.record_viewable?(Date.current - 365)

    @organization.update!(trial_ends_at: 3.days.from_now, subscription_status: nil)
    assert_nil @organization.record_view_days
    assert @organization.record_viewable?(Date.current - 5000)

    @organization.update!(plan: "corporate")
    assert_nil @organization.record_view_days
    assert @organization.record_viewable?(Date.current - 5000)

    @organization.update!(plan: "complimentary")
    assert_nil @organization.record_view_days
  end
end
