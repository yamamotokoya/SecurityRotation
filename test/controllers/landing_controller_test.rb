require "test_helper"

class LandingControllerTest < ActionDispatch::IntegrationTest
  test "ログインしていない人が / を開くと紹介ページが出る" do
    get root_url
    assert_response :success
    assert_select "h1", text: /配置と休憩は迷わず決まる/
    assert_select "h2", text: "料金"
    assert_select "h2", text: "よくある質問"
    assert_select "meta[property='og:url'][content='https://app.rotepon.com/']"
    assert_select "meta[name='description']"
    # 料金は Organization の定数から出す
    assert_includes response.body, "月#{Organization::MONTHLY_PRICE_YEN}"
    assert_includes response.body, "月9,800"
    assert_includes response.body, "98,000円"
    assert_includes response.body, "88,200円"
    assert_includes response.body, "#{Organization::FREE_ATTENDANCE_LIMIT}人</strong>まで"
    assert_includes response.body, "#{Organization::PERSONAL_ATTENDANCE_LIMIT}人</strong>まで"
    # 申し込み・ログイン・規約へのリンク
    assert_select "a[href='#{signup_path}']", minimum: 1
    assert_select "a[href='#{new_session_path}']", minimum: 1
    assert_select "a[href='#{apply_path(type: "corporate")}']", minimum: 1
    assert_select "a[href='#{terms_path}']"
    assert_select "a[href='#{privacy_path}']"
    assert_select "a[href='#{tokushoho_path}']"
  end

  test "紹介ページでは古い呼び方(隊員・ポスト・循環グループ・巡回順)を使わない" do
    get root_url
    %w[隊員 ポスト 循環グループ 巡回順].each do |word|
      assert_not_includes response.body, word
    end
  end

  test "ログインの記録が古くて使えないときも、紹介ページが出る" do
    user = users(:one)
    sign_in_as user
    user.sessions.destroy_all
    get root_url
    assert_response :success
    assert_select "h1", text: /配置と休憩は迷わず決まる/
  end

  test "ログイン中の人が / を開くと、今まで通り配置画面が出る" do
    sign_in_as users(:one)
    get root_url
    assert_response :success
    assert_select ".lp-catch", count: 0
    assert_select "body.lp", count: 0
  end

  test "個人の申し込みが閉じているときは、法人の申し込みと「準備中」を出し、/signup へのリンクは出さない" do
    Rails.env.stub(:production?, true) do
      get root_url
    end
    assert_response :success
    assert_select "a[href='#{signup_path}']", count: 0
    assert_select ".lp-cta a[href='#{apply_path(type: "corporate")}']", text: "法人プランの申し込み"
    assert_includes response.body, "個人の申し込みは準備中です"
  end
end
