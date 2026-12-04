require "test_helper"

# 運営者の申し込みの一覧と、テストの印(OperatorSignupsController の先頭)
class OperatorSignupsTest < ActionDispatch::IntegrationTest
  setup do
    @trial = Organization.start_personal_trial(name: "○○ビル")
    @trial.save!
    @trial.sites.create!(name: "○○ビル")
    @trial.users.create!(email_address: "trial@example.com", password: "password123", role: "admin")
    @stopped = Organization.start_personal_trial(name: Organization::UNNAMED)
    @stopped.save!
    @application = CorporateApplication.create!(company_name: "A警備", office_name: "本社", contact_name: "佐藤", email_address: "a@example.com",
                                                billing_cycle: "monthly", payment_method: "invoice", message: "来月から使いたい")
  end

  test "運営者でない人・ログインしていない人には 404" do
    get operator_signups_path
    assert_response :not_found
    patch operator_signup_test_path(@trial)
    assert_response :not_found

    sign_in_as users(:one)
    get operator_signups_path
    assert_response :not_found
    patch operator_application_test_path(@application), params: { test_marked: true }
    assert_response :not_found
    assert_not @application.reload.test_marked
  end

  test "運営者は、個人の申し込みの進み具合と法人の申し込みの中身を見られる" do
    users(:one).update!(operator: true)
    sign_in_as users(:one)
    get operator_signups_path
    assert_response :success
    assert_select "#organization-#{@trial.id}", text: /trial@example\.com/
    assert_select "#organization-#{@trial.id} .signup-steps .is-done", text: /現場を登録した/
    assert_select "#organization-#{@stopped.id} .signup-steps .is-todo", text: /現場を登録した/
    assert_select "#application-#{@application.id}", text: /佐藤.*a@example\.com.*来月から使いたい/m
    # 見本の会社は出さない
    DemoSite.create!
    get operator_signups_path
    assert_no_match DemoSite::COMPANY_NAME, response.body
  end

  test "来た元に動画ごとの印を添えて「X / v3」と出す" do
    @trial.update!(first_touch_source: "x", first_touch_page: "landing", first_touch_content: "v3")
    @application.update!(first_touch_source: "threads", first_touch_page: "event", first_touch_content: "event1")
    users(:one).update!(operator: true)
    sign_in_as users(:one)
    get operator_signups_path
    assert_select "#organization-#{@trial.id} .signup-first-touch dd", text: /\AX \/ v3（最初に開いたのは紹介ページ）/
    assert_select "#application-#{@application.id} .signup-first-touch dd", text: /\AThreads \/ event1/
  end

  test "テストの印を付けると数字から外れ、もう一度押すと戻る" do
    users(:one).update!(operator: true)
    sign_in_as users(:one)
    range = Date.current..Date.current
    signups = -> { Funnel.new(range).personal_steps.find { |step| step.key == :signups }.count }
    applications = -> { Funnel.new(range).corporate_steps.last.count }
    assert_equal 2, signups.call
    assert_equal 1, applications.call

    patch operator_signup_test_path(@stopped), params: { test_marked: true }
    assert_redirected_to operator_signups_path(anchor: "organization-#{@stopped.id}")
    patch operator_signup_test_path(@stopped), params: { test_marked: true } # 二度押ししても付いたまま
    assert @stopped.reload.test_marked
    patch operator_application_test_path(@application), params: { test_marked: true }
    assert_equal 1, signups.call
    assert_equal 0, applications.call
    get operator_signups_path
    assert_select "#organization-#{@stopped.id} .badge", text: "テスト"
    assert_select "#organization-#{@stopped.id} button", text: "テストを外す"

    patch operator_signup_test_path(@stopped), params: { test_marked: false }
    assert_equal 2, signups.call
  end

  test "テストの会社のアンケートは、数字の画面の声・件数に入れない" do
    feedback = Feedback.unscoped.new(organization_id: @stopped.id, email_address: "stopped@example.com", plan_status: "trial", body: "試しに書いた")
    feedback.save!(validate: false)
    funnel = -> { Funnel.new(Date.current..Date.current) }
    assert_includes funnel.call.feedbacks.map(&:id), feedback.id
    before = funnel.call.feedback_count

    @stopped.update!(test_marked: true)
    assert_equal before - 1, funnel.call.feedback_count
    assert_not_includes funnel.call.feedbacks.map(&:id), feedback.id
  end
end
