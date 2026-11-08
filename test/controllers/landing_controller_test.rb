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

  test "本番でも個人の申し込みを開けたら(SIGNUP_ENABLED)、紹介ページに「無料で試す」が出る" do
    Rails.env.stub(:production?, true) do
      ENV["SIGNUP_ENABLED"] = "1"
      get root_url
    ensure
      ENV.delete("SIGNUP_ENABLED")
    end
    assert_response :success
    assert_select ".lp-cta a[href='#{signup_path}']", text: "#{Organization::TRIAL_DAYS}日間 無料で試す"
    assert_not_includes response.body, "個人の申し込みは準備中です"
  end

  test "紹介ページの上の「料金」から、料金の欄へ飛べる" do
    get root_url
    assert_select ".lp-nav a[href='#price']", text: "料金"
    assert_select "section#price h2", text: "料金"
  end

  test "紹介ページの上のメニューに「できること」があり、ロゴはページの中に書いた図で出す" do
    get root_url
    assert_select ".lp-nav a[href='#features']", text: "できること"
    assert_select "section#features h2", text: "ローテポンでできること"
    assert_select ".lp-nav .lp-logo svg.lp-logo-mark rect", count: 9
    assert_select ".lp-plan-main .lp-plan-flag", text: "おすすめ"
  end

  test "紹介ページの「できること」の1番目に、スタッフの評価 S〜D を考えた自動配置を大きく出す" do
    get root_url
    assert_select "section#features .lp-feature-main h3", text: /S〜D の評価で、自動で決める/
    %w[S A B C].each do |grade|
      assert_select ".lp-feature-main .lp-assign .lp-level", text: grade
    end
    # D は見本の名札には出さず、凡例で「責任者が付ける」と添える
    assert_select ".lp-feature-main .lp-assign .lp-level", text: "D", count: 0
    assert_select ".lp-feature-main .lp-level-legend dd", text: "要注意（責任者が付ける）"
    assert_select ".lp-feature-main .lp-level-legend dd", text: "班のリーダーを任せられる"
    assert_select ".lp-feature-main .lp-reason", text: "A以上が1人必要なため、A の鈴木さんを選択"
    assert_select ".lp-feature-main .lp-reason", text: "重要な配置場所のため、S の山本さんを選択"
    # 見本の組み合わせは標準の方針で配置した結果と同じ(正面入口=S+B、搬入口=A+C)
    assert_select ".lp-feature-main .lp-assign li:nth-child(1) .lp-level", text: /\A[SB]\z/, count: 2
    assert_select ".lp-feature-main .lp-assign li:nth-child(2) .lp-level", text: /\A[AC]\z/, count: 2
    assert_select ".lp-feature-main .lp-mock-note", text: /評価は責任者だけが見られます/
    assert_select ".lp-hero .lp-hero-point", text: /S〜D の評価/
    # 前の言い方(信頼の3段階)は使わない
    assert_not_includes response.body, "信頼"
    assert_not_includes response.body, "任せられる・ふつう・要注意"
    # 一緒にできない組み合わせの言い方は変えない
    assert_includes response.body, "自動で配置するとき、一緒にできない2人は同じ配置場所に入れません"
  end

  test "よくある質問に、経験の浅い人とベテランの組み合わせと、評価が本人に見えるかを載せる" do
    get root_url
    assert_select ".lp-faq dt", text: "経験の浅い人とベテランの組み合わせも考えてくれますか？"
    assert_select ".lp-faq dt", text: "スタッフへの評価は、スタッフ本人に見えますか？"
    assert_select ".lp-faq dd", text: /\A見えません。S〜D の評価は/
  end
end
