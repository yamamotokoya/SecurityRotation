require "test_helper"

# アンケートで試用を延ばした会社の、Stripe の試用の終わりをずらす(StripeTrialExtensionJob の先頭)。
# Stripe は呼ばない(スタブ)
class StripeTrialExtensionJobTest < ActiveJob::TestCase
  include ActionMailer::TestHelper

  setup do
    @organization = organizations(:one)
    signup_date = Date.current - 9
    @organization.update!(plan: "personal", trial_started_at: signup_date.in_time_zone, stripe_subscription_id: "sub_test_1",
                          subscription_status: "trialing", trial_ends_at: Organization.trial_end_for(signup_date, 28),
                          trial_extended_at: Time.current)
    @new_end = @organization.trial_ends_at.to_i
  end

  def subscription(status:, trial_end:)
    Stripe::Subscription.construct_from(id: "sub_test_1", status:, trial_end:)
  end

  def run_with(found)
    calls = []
    Stripe::Subscription.stub(:retrieve, found) do
      Stripe::Subscription.stub(:update, ->(id, params) { calls << [ id, params ] }) do
        StripeTrialExtensionJob.perform_now(@organization)
      end
    end
    calls
  end

  test "Stripe が試用中なら、試用の終わりを会社の新しい終わりにずらす(日割りなし)" do
    old_end = Organization.trial_end_for(Date.current - 9, 14).to_i
    calls = run_with(subscription(status: "trialing", trial_end: old_end))
    assert_equal [ [ "sub_test_1", { trial_end: @new_end, proration_behavior: "none" } ] ], calls
  end

  test "請求済み(active)・もうずれている・定期支払いが無い・試用が終わった会社では、Stripe を変えない" do
    assert_empty run_with(subscription(status: "active", trial_end: nil))
    assert_empty run_with(subscription(status: "trialing", trial_end: @new_end))

    @organization.update!(stripe_subscription_id: nil)
    Stripe::Subscription.stub(:retrieve, ->(*) { flunk "Stripe に問い合わせない" }) do
      StripeTrialExtensionJob.perform_now(@organization)
    end

    @organization.update!(stripe_subscription_id: "sub_test_1", trial_ends_at: 1.day.ago)
    Stripe::Subscription.stub(:retrieve, ->(*) { flunk "Stripe に問い合わせない" }) do
      StripeTrialExtensionJob.perform_now(@organization)
    end
  end

  test "失敗したら間隔をあけてやり直し、5回目も失敗したら運営者にメールで知らせる" do
    failing = ->(*) { raise Stripe::APIConnectionError, "接続できません" }
    Stripe::Subscription.stub(:retrieve, failing) do
      assert_enqueued_with(job: StripeTrialExtensionJob, args: [ @organization, 2 ]) { StripeTrialExtensionJob.perform_now(@organization) }
      assert_enqueued_emails 1 do
        StripeTrialExtensionJob.perform_now(@organization, StripeTrialExtensionJob::MAX_ATTEMPTS)
      end
    end
    perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob)
    mail = ActionMailer::Base.deliveries.last
    assert_equal [ CorporateApplicationMailer::OPERATOR_EMAIL ], mail.to
    assert_includes mail.subject, "Stripe の試用の終わりをずらせませんでした"
    assert_not_includes mail.subject, "請求済みの可能性"
    assert_includes mail.body.to_s, "sub_test_1"
    assert_includes mail.body.to_s, @new_end.to_s
  end

  test "延ばす前の試用の終わりまでの残りが短いときは、やり直しの間隔を縮める。過ぎていたら件名に「請求済みの可能性」" do
    original_end = @organization.original_trial_ends_at
    assert_equal Organization.trial_end_for(Date.current - 9, 14), original_end
    assert_equal 5.minutes, StripeTrialExtensionJob.retry_wait(@organization, 1, now: original_end - 3.days)
    assert_equal 40.minutes, StripeTrialExtensionJob.retry_wait(@organization, 4, now: original_end - 3.days)
    assert_equal 10.minutes, StripeTrialExtensionJob.retry_wait(@organization, 4, now: original_end - 40.minutes), "残りの4分の1"
    assert_equal 1.minute, StripeTrialExtensionJob.retry_wait(@organization, 3, now: original_end - 2.minutes), "最短1分"
    assert_equal 1.minute, StripeTrialExtensionJob.retry_wait(@organization, 3, now: original_end + 1.hour)

    assert_not StripeTrialExtensionJob.charge_possible?(@organization, now: original_end - 1.minute)
    assert StripeTrialExtensionJob.charge_possible?(@organization, now: original_end + 1.second)
    travel_to(original_end + 1.hour) do
      Stripe::Subscription.stub(:retrieve, ->(*) { raise Stripe::APIConnectionError, "接続できません" }) do
        StripeTrialExtensionJob.perform_now(@organization, StripeTrialExtensionJob::MAX_ATTEMPTS)
      end
    end
    perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob)
    mail = ActionMailer::Base.deliveries.last
    assert_includes mail.subject, "（請求済みの可能性）"
    assert_includes mail.body.to_s, "最初の請求が済んでいるかもしれません"
  end
end
