require "test_helper"

class RegistrationsControllerTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  def signup_params(**overrides)
    { signup: { email_address: "new@example.com", password: "password123", terms_agreed: "1", website: "" }.merge(overrides) }
  end

  test "申し込むと会社・管理者ができ、14日目の終わりまでのお試しが付き、確認のメールが届き、現場の登録へ進む" do
    assert_emails 1 do
      perform_enqueued_jobs { post signup_url, params: signup_params }
    end
    assert_redirected_to new_site_setup_url

    user = User.find_by!(email_address: "new@example.com")
    assert user.admin?
    assert_not user.email_verified?
    organization = user.organization
    assert organization.personal?
    assert organization.in_trial?
    assert_in_delta Time.current, organization.trial_started_at, 1.minute
    assert_equal (Date.current + 13).in_time_zone.change(hour: 23, min: 59, sec: 59), organization.trial_ends_at
    assert_nil organization.trial_extended_at
    assert_empty organization.sites, "現場は、次の現場の登録で作る"
    assert_equal Organization::UNNAMED, organization.name

    # 現場を作る前にほかの画面を開いても、現場の登録へ戻す
    get posts_url
    assert_redirected_to new_site_setup_url

    get new_site_setup_url
    assert_response :success
    assert_select "input[name='site[name]']"
    assert_select "input[name='site[start_time]'][value='08:00']"
    assert_select "input[name='site[end_time]'][value='17:00']"

    post site_setup_url, params: { site: { name: "○○ビル", start_time: "09:00", end_time: "18:00" } }
    assert_redirected_to rotation_url(anchor: "onboarding")
    # お試しの期間は上の帯に出ているので、お知らせでは次にやることだけを言う
    assert_equal "現場「○○ビル」を登録しました。下の「はじめにやること」から進めてください。", flash[:notice]
    site = organization.sites.sole
    assert_equal "09:00〜18:00", site.hours_label
    assert_equal "○○ビル", organization.reload.name, "仮の会社名は現場名にそろえる"

    # そのままログインしていて、自分の現場が開く。現場の登録はもう開かない
    get posts_url
    assert_response :success
    assert_no_match "FixturePostOne", response.body
    get new_site_setup_url
    assert_redirected_to rotation_url
  end

  test "現場の登録を通らずに会社の設定で現場を足しても、仮の会社名を現場名にそろえる" do
    post signup_url, params: signup_params
    organization = User.find_by!(email_address: "new@example.com").organization
    post organization_sites_url, params: { site: { name: "△△ホール" } }
    assert_equal "△△ホール", organization.reload.name
  end

  test "現場の登録を二重に送っても、現場は1つだけ" do
    post signup_url, params: signup_params
    organization = User.find_by!(email_address: "new@example.com").organization
    organization.sites.create!(name: "先に作った現場") # 1つ目の送信が先に済んだ
    assert_no_difference -> { organization.sites.count } do
      post site_setup_url, params: { site: { name: "○○ビル", start_time: "09:00", end_time: "18:00" } }
    end
    assert_redirected_to rotation_url
  end

  test "現場の登録で、現場名か始業・終業が無ければ作らずにエラーを出す" do
    post signup_url, params: signup_params
    organization = User.find_by!(email_address: "new@example.com").organization

    post site_setup_url, params: { site: { name: "", start_time: "09:00", end_time: "18:00" } }
    assert_response :unprocessable_content
    assert_match "現場名を入力してください", response.body

    post site_setup_url, params: { site: { name: "○○ビル", start_time: "", end_time: "" } }
    assert_response :unprocessable_content
    assert_match "始業を入れてください", response.body
    assert_empty organization.sites.reload
  end

  test "見えない入力欄に何か入っていたら作らない" do
    assert_no_difference("User.count") { post signup_url, params: signup_params(website: "http://spam") }
  end

  test "見本のアドレス(@demo.invalid)では申し込めない" do
    assert_no_difference("User.count") { post signup_url, params: signup_params(email_address: "x@Demo.Invalid") }
    assert_response :unprocessable_content
    assert_match "メールアドレスは使えません", response.body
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

  test "申し込みの画面は、上の説明を3行の箇条にし、パスワードを表示して確かめられる" do
    get signup_url
    assert_response :success
    assert_select ".signup-points li", 3
    assert_select ".signup-points", text: /カードの登録はいりません/
    assert_select "details.signup-detail", text: /1日の出勤が#{Organization::FREE_ATTENDANCE_LIMIT}人まで/
    assert_select "[data-controller='password-toggle'] input[type=password][name='signup[password]']"
    assert_select "button.password-toggle[hidden]", text: "表示する"
  end

  test "始めたばかりの会社は、最初の一歩を2つから選べ、はじめにやることは手順より先に出る" do
    post signup_url, params: { signup: { email_address: "first-step@example.com", password: "password123", terms_agreed: "1" } }
    post site_setup_url, params: { site: { name: "△△ビル", start_time: "09:00", end_time: "18:00" } }
    follow_redirect!
    assert_response :success
    assert_select ".onboarding-start .onboarding-start-choice", 2
    assert_select ".onboarding-start form[action=?]", load_sample_onboarding_path
    assert_select "details.onboarding-later .onboarding-item", 6
    assert_match(/id="onboarding".*class="steps"/m, response.body, "はじめにやることは手順より上")
    assert_select ".account-notice", text: /すべての機能を無料で使えます/
    assert_select ".account-notice", text: /そのあとも1日の出勤/, count: 0
  end

end
