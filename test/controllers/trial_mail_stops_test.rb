require "test_helper"

# 試用の案内メールを止める(ログイン不要。メールのリンクの署名つきトークン)
class TrialMailStopsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @organization = Organization.create!(name: "試用の会社", plan: "personal", trial_ends_at: 25.days.from_now)
    Site.create!(name: "試用の現場", organization: @organization)
    @user = @organization.users.create!(email_address: "trial@example.com", password: "password1",
                                        role: "admin", email_verified_at: 5.days.ago)
    @token = @user.generate_token_for(:trial_mail_stop)
  end

  test "ログインせずに確認の画面を開き、押すと止まり、止めたことを画面に出す" do
    get trial_mail_stop_path(@token)
    assert_response :success
    assert_includes response.body, "trial@example.com"
    assert_select "button", "案内メールを止める"
    assert_nil @user.reload.trial_mails_stopped_at # 開いただけでは止めない

    post trial_mail_stop_path(@token)
    assert_redirected_to trial_mail_stop_path(@token)
    assert @user.reload.trial_mails_stopped?
    follow_redirect!
    assert_includes response.body, "試用の案内メールを止めました。"
    assert_includes response.body, "試用の案内メールは止めています"
    assert_select "button", { text: "案内メールを止める", count: 0 }
  end

  test "止めたあとは、試用の案内メールが届かない" do
    post trial_mail_stop_path(@token)
    Current.reset
    perform_enqueued_jobs do
      travel_to(@organization.trial_ends_at - 5.days + 1.minute) { SendTrialMailsJob.perform_now }
    end
    assert_empty TrialMailDelivery.where(organization: @organization)
    assert_emails(0) { perform_enqueued_jobs }
  end

  test "止めても、パスワードの再設定のメールは届く" do
    post trial_mail_stop_path(@token)
    assert_emails 1 do
      perform_enqueued_jobs { post passwords_path, params: { email_address: "trial@example.com" } }
    end
  end

  test "改ざんしたトークン・別の用途のトークンでは止められない" do
    tampered = @token.sub(/.\z/) { |c| c == "a" ? "b" : "a" }
    [ tampered, "nonsense", @user.generate_token_for(:email_verification) ].each do |token|
      get trial_mail_stop_path(token)
      assert_response :not_found
      assert_includes response.body, "リンクが正しくありません"
      post trial_mail_stop_path(token)
      assert_response :not_found
    end
    assert_nil @user.reload.trial_mails_stopped_at
  end

  test "ほかの人のトークンで、自分以外の人は止まらない" do
    other = @organization.users.create!(email_address: "other@example.com", password: "password1", role: "manager")
    post trial_mail_stop_path(other.generate_token_for(:trial_mail_stop))
    assert other.reload.trial_mails_stopped?
    assert_not @user.reload.trial_mails_stopped?
  end

  test "ログイン中に開いても使える" do
    sign_in_as users(:one)
    post trial_mail_stop_path(@token)
    assert @user.reload.trial_mails_stopped?
  end
end
