require "test_helper"

class HelpControllerTest < ActionDispatch::IntegrationTest
  test "上の帯の「使い方」を押すと、使い方のページが開く" do
    sign_in_as users(:one)
    get rotation_path
    assert_select ".navbar a.nav-link[href=?]", help_path, text: "使い方"

    get help_path
    assert_response :success
    assert_select "h1", text: "使い方"
    %w[毎日の流れ 各画面の役割 評価 よくある操作 困ったとき].each do |heading|
      assert_select "h2", text: /#{heading}/
    end
    # 毎日の流れは4つ(「自動で配置する」と「時間割を作る」は［配置から時間割まで作る］の1つにまとめた)
    assert_select ".help-flow li", 4
    assert_select ".help-flow strong", text: "配置から時間割まで作る"
    assert_no_match "ひな形", response.body
    assert_select "a[href=?]", "mailto:support@rotepon.com"
  end

  test "使い方のページの文に「最適」「必ず」「公平」を使わない" do
    sign_in_as users(:one)
    get help_path
    text = css_select(".help-page").text
    %w[最適 必ず 公平].each { |word| assert_no_match word, text }
  end

  test "評価の日数は、今の現場の設定を出す" do
    sign_in_as users(:one)
    sites(:one).update!(grade_b_days: 12, grade_a_days: 45)
    get help_path
    assert_select ".help-grade-table", text: /出勤45日で自動/
    assert_select ".help-grade-table", text: /出勤12日で自動/
  end

  test "「はじめにやること」は、使い方のページからもう一度出せる" do
    sign_in_as users(:one)
    post dismiss_onboarding_path
    get help_path
    assert_select "form[action=?] button", reopen_onboarding_path, text: "はじめにやることを、もう一度出す"

    post reopen_onboarding_path
    assert_nil users(:one).reload.onboarding_dismissed_at
  end

  test "ログインしていないと見られない" do
    get help_path
    assert_redirected_to new_session_path
  end
end
