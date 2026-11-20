require "test_helper"

class RegistrationsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  def signup_params(**overrides)
    { signup: { email_address: "new@example.com", password: "password123", site_name: "○○ビル", terms_agreed: "1", website: "" }.merge(overrides) }
  end

  test "申し込むと会社・現場・管理者ができ、14日目の終わりまでのお試しが付き、確認のメールが届く" do
    assert_emails 1 do
      perform_enqueued_jobs { post signup_url, params: signup_params }
    end
    assert_redirected_to rotation_url(anchor: "onboarding")
    assert_match(/\A登録しました。2週間（\d+月\d+日\(.\)まで）は、法人プランと同じく、すべての機能を無料で使えます。/, flash[:notice])

    user = User.find_by!(email_address: "new@example.com")
    assert user.admin?
    assert_not user.email_verified?
    organization = user.organization
    assert organization.personal?
    assert organization.in_trial?
    assert_in_delta Time.current, organization.trial_started_at, 1.minute
    assert_equal (Date.current + 13).in_time_zone.change(hour: 23, min: 59, sec: 59), organization.trial_ends_at
    assert_nil organization.trial_extended_at
    assert_equal [ "○○ビル" ], organization.sites.pluck(:name)

    # そのままログインしていて、自分の現場が開く
    get posts_url
    assert_response :success
    assert_no_match "FixturePostOne", response.body
  end

  test "見えない入力欄に何か入っていたら作らない" do
    assert_no_difference("User.count") { post signup_url, params: signup_params(website: "http://spam") }
  end

  test "同意が無い・登録済みのアドレスなら作らずにエラーを出す" do
    assert_no_difference("User.count") { post signup_url, params: signup_params(terms_agreed: "0") }
    assert_response :unprocessable_content
    assert_match "同意してください", response.body

    assert_no_difference("User.count") { post signup_url, params: signup_params(email_address: users(:one).email_address) }
    assert_match "すでに登録されています", response.body
  end

  test "本番で SIGNUP_ENABLED が無ければ申し込みは開かない" do
    Rails.env.stub(:production?, true) do
      get signup_url
      assert_response :not_found
    end
  end

  test "確認のリンクを開くと確認済みになり、古いリンク・壊れたリンクでは確認されない" do
    user = users(:one)
    token = user.generate_token_for(:email_verification)

    get verify_email_url("broken")
    assert_nil user.reload.email_verified_at

    get verify_email_url(token)
    assert user.reload.email_verified?

    other = users(:two)
    old_token = other.generate_token_for(:email_verification)
    other.update!(email_address: "changed@example.com")
    get verify_email_url(old_token)
    assert_not other.reload.email_verified?
  end

  test "パスワードを設定し直せ、壊れたトークンでは変えられない" do
    user = users(:one)
    assert_emails 1 do
      perform_enqueued_jobs { post passwords_url, params: { email_address: user.email_address } }
    end

    put password_url("broken"), params: { password: "newpassword1", password_confirmation: "newpassword1" }
    assert_redirected_to new_password_url

    put password_url(user.password_reset_token), params: { password: "newpassword1", password_confirmation: "newpassword1" }
    assert_redirected_to new_session_url
    assert User.authenticate_by(email_address: user.email_address, password: "newpassword1")
  end

  test "登録されていないアドレスでも同じ案内を出し、メールは送らない" do
    assert_no_emails do
      perform_enqueued_jobs { post passwords_url, params: { email_address: "nobody@example.com" } }
    end
    assert_redirected_to new_session_url
  end
end
