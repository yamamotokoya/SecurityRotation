require "test_helper"

# 「会社に頼む」ための1枚(/for-company。ForCompaniesController の先頭)と、そこへの導線
class ForCompaniesControllerTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

  setup { VisitorMemory.reset! }
  teardown { VisitorMemory.reset! }

  def visit(ip: "203.0.113.9", referer: nil)
    headers = { "User-Agent" => BROWSER, "REMOTE_ADDR" => ip }
    headers["Referer"] = referer if referer
    get "/for-company", headers:
  end

  def yen(amount) = ActiveSupport::NumberHelper.number_to_delimited(amount)

  test "ログインなしで開け、見出し・canonical・説明がある" do
    visit
    assert_response :success
    assert_select "body.lp"
    assert_select "h1", "ローテポン 法人プランのご案内"
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/for-company", count: 1
    assert_select "meta[name=description][content]", count: 1
    %w[ローテポンとは 現場で楽になること 無料プランと法人プランのちがい 申し込み方].each do |heading|
      assert_select "h2", heading
    end
  end

  test "オレンジのボタンは法人の申し込みの1つだけ。印刷のボタンは JavaScript が動くときだけ出す" do
    visit
    assert_select ".lp-btn-primary", count: 1
    assert_select "a.lp-btn-primary[href=?]", apply_path(type: "corporate"), text: "法人プランを申し込む"
    assert_select "button[data-controller=print][data-action='print#print'][hidden]", text: /印刷する \/ PDF で保存/
    assert_select "script[type=importmap]", count: 1
    # 印刷したときに申し込みの画面のアドレスが読めるよう、文字でも書く
    assert_select ".lp-fc-print-only", text: /#{Regexp.escape("https://app.rotepon.com/apply?type=corporate")}/
  end

  test "来たときの utm_source を申し込みのボタンへ引き継ぐ" do
    get "/for-company?utm_source=line", headers: { "User-Agent" => BROWSER }
    assert_select "a.lp-btn-primary[href=?]", apply_path(type: "corporate", utm_source: "line")
  end

  test "金額・人数は Organization の定数どおり(税込)" do
    visit
    body = css_select("main").text
    assert_includes body, "法人プランの料金（税込）"
    assert_includes body, "月#{yen(Organization::CORPORATE_MONTHLY_PRICE_YEN)}円"
    assert_includes body, "年#{yen(Organization::CORPORATE_YEARLY_PRICE_YEN)}円"
    # 料金は無料と法人の2つだけ(2026-12-08)。個人プランの金額・年払いの値引きは出さない
    assert_not_includes body, "初年度"
    assert_not_includes body, "円引き"
    assert_not_includes body, "月#{Organization::MONTHLY_PRICE_YEN}円"
    assert_includes body, "#{Organization::FREE_ATTENDANCE_LIMIT}人まで"
    assert_includes body, "直近#{Organization::RECORD_VIEW_DAYS_FREE}日"
    assert_includes body, "最長#{Organization::CSV_EXPORT_MAX_DAYS}日分"
    assert_includes body, "請求書"
    assert_includes body, "Stripe"
  end

  test "言い切りの言葉と古い呼び方を使わない" do
    visit
    text = css_select("main").text + css_select("h1, .lp-fc-lead").text
    %w[最適 必ず 公平 隊員 ポスト 循環グループ 巡回順 絶対].each { |word| assert_not_includes text, word, word }
    assert_no_match(/手で(?!す)/, text)
  end

  test "見た人を for_company として数える(ログイン中は数えない)" do
    visit
    visit referer: "https://line.me/"
    visit ip: "198.51.100.7", referer: "https://line.me/"
    assert_equal 2, DailyPageVisit.where(page: "for_company").sum(:visitors)
    assert_equal 3, DailyPageVisit.where(page: "for_company").sum(:views)

    sign_in_as users(:one)
    get "/for-company", headers: { "User-Agent" => BROWSER, "REMOTE_ADDR" => "192.0.2.1" }
    assert_response :success
    assert_equal 3, DailyPageVisit.where(page: "for_company").sum(:views)
  end

  test "数字の画面に、見た人の数が出る" do
    DailyPageVisit.create!(date: Date.current, page: "for_company", source: "direct", utm_source: "", visitors: 4, views: 6)
    users(:one).update!(operator: true)
    sign_in_as users(:one)
    get funnel_path
    assert_response :success
    assert_select "a[href=?]", for_company_path, text: "「会社に頼む」ための1枚"
    assert_includes response.body, "4人（6回）"
  end

  test "支払いの画面: 個人プランにだけ、この1枚へのリンクを出す" do
    organization = organizations(:one)
    organization.update!(plan: "personal", trial_ends_at: 10.days.from_now)
    sign_in_as users(:one)
    get billing_path
    assert_select "#corporate a[href=?]", for_company_path, text: "この1枚"

    organization.update!(plan: "corporate")
    get billing_path
    assert_select "a[href=?]", for_company_path, count: 0
  end

  test "上限の案内(2つ目の現場・管理者の追加・CSV・トラブル報告)から開ける。上限の無い会社には出さない" do
    sign_in_as users(:one)
    get organization_path
    assert_select "a[href=?]", for_company_path, count: 0
    get records_path
    assert_select "a[href=?]", for_company_path, count: 0

    # お試しのあとの個人プラン(お試し中は法人の機能も使えるので、案内は出ない)
    organizations(:one).update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: "active")
    get organization_path
    assert_select "a[href=?]", for_company_path, count: 1 # 現場とログインの案内で、ボタンの組は1つ
    assert_select ".plan-guide[data-plan-guide=site]"
    assert_select ".plan-guide[data-plan-guide=user]"
    get records_path
    assert_select ".record-export-locked a[href=?]", for_company_path
    get trouble_reports_path
    assert_select ".trouble-plan-guide a[href=?]", for_company_path
  end

  test "読む JavaScript は印刷のボタンの分だけ(管理画面の Turbo・Stimulus 一式・sortablejs は先読みも読み込みもしない)" do
    visit
    preloads = css_select("link[rel=modulepreload]").map { |node| node["href"] }
    assert_equal 3, preloads.size
    assert preloads.all? { |href| href.match?(%r{/assets/(stimulus\.min|controllers/print_controller|print_page)-}) }, preloads.inspect
    %w[turbo sortable application confirm_dialog stimulus-loading].each do |name|
      assert preloads.none? { |href| href.include?(name) }, name
    end
    modules = css_select("script[type=module]").map(&:text)
    assert_equal [ %(import "print_page") ], modules
  end

  test "比べる表の下に、お試し中と無料プランの中身を定数どおりに書く" do
    visit
    note = css_select(".lp-fc-table-note").text
    assert_includes note, "最初の#{Organization.trial_label}（アンケートに答えると#{Organization.extended_total_label}）のお試し中は、法人プランと同じく使えます"
    assert_includes note, "法人の機能は法人プランにするまで使えません"
    assert_includes note, "1日の出勤#{Organization::FREE_ATTENDANCE_LIMIT}人まで"
    assert_includes note, "直近#{Organization::RECORD_VIEW_DAYS_FREE}日"
  end

  test "データの削除のあとも、バックアップに一定の期間残ることを書く" do
    visit
    assert_includes css_select("main").text, "削除したあとも、サーバーのバックアップには、一定の期間残ります。"
  end

  test "申し込み方の手順に、申し込みの画面の必須の項目をすべて書く" do
    get apply_path(type: "corporate")
    required = css_select("[data-applicant-type-target=corporate] .form-label.required").map { |node| node.text.sub(/（.*）\z/, "").strip }
    assert_equal %w[会社名 事業所名 担当者名 メールアドレス 払い方 支払い方法], required

    visit
    step = css_select(".lp-fc-steps li").first.text
    required.each { |label| assert_includes step, label, label }
  end

  test "記録の画面で、見られる期間の外の日を開いたとき(個人プランの支払い中)に、この1枚へのリンクを出す" do
    organizations(:one).update!(plan: "personal", trial_ends_at: 1.day.ago, subscription_status: "active")
    sign_in_as users(:one)
    get records_path(date: (Date.current - Organization::RECORD_VIEW_DAYS_PERSONAL - 5).iso8601)
    assert_response :success
    assert_select ".notice-card a[href=?]", for_company_path
  end

  test "法人プランの会社のトラブル報告には、この1枚へのリンクを出さない" do
    organizations(:one).update!(plan: "corporate")
    sign_in_as users(:one)
    get trouble_reports_path
    assert_response :success
    assert_select ".trouble-plan-guide", count: 0
    assert_select "a[href=?]", for_company_path, count: 0
  end

  test "切り替えのときに、(2026-12-08 より前からの)個人プランの月額は運営者が止めると書く(/for-company と、支払い中の会社の /billing)" do
    visit
    assert_includes css_select("main").text, "個人プラン（2026年12月8日より前のお申し込み）をお支払い中のときは、切り替えのときに月額のお支払いを運営者が止めます"

    organizations(:one).update!(plan: "personal", trial_ends_at: 10.days.from_now, subscription_status: "trialing")
    sign_in_as users(:one)
    get billing_path
    assert_select "#corporate li", text: "切り替えのときに、個人プランの月額のお支払いは運営者が止めます（払い済みの月の日割りの返金はしません）"
  end

  test "法人の料金を日割りでも見せ、シフト表の次の配置と休憩回しと名乗る(シフト管理・管制とは名乗らない)" do
    visit
    body = css_select("main").text
    assert_includes body, "1日あたり約#{(Organization::CORPORATE_MONTHLY_PRICE_YEN.to_r / 30).round}円"
    assert_includes body, "1日あたり約#{(Organization::CORPORATE_YEARLY_PRICE_YEN.to_r / 365).round}円"
    assert_includes body, "月払いを30日、年払いを365日で割った目安です"
    assert_includes body, "初期費用はかかりません"
    assert_includes body, "シフト表で決まったその日の出勤者を"
    assert_includes body, "スタッフはアプリもログインもいりません"
    assert_includes body, "シフト表づくり（誰が何日に出勤するか）や、勤怠管理・給与計算の機能はありません"
    %w[管制 シフト管理システム AI].each { |word| assert_not_includes body, word, word }
    assert_equal %w[休憩回し 伝える 配置 記録], css_select(".lp-fc-ease dt").map(&:text)
  end

  test "まずお試しで現場で試し、続けるときに法人で契約する流れを出す(2026-12-08 案X)" do
    visit
    assert_select "h2", "導入の流れ"
    assert_equal %w[現場で試す 会社で決める 法人プランで契約する], css_select(".lp-fc-flow strong").map(&:text)
    assert_select ".lp-fc-trial a[href=?]", signup_path, text: "#{Organization.trial_label}の無料お試し"
    assert_select ".lp-btn-primary", count: 1
  end

  test "お試しの申し込みが閉じているあいだは、導入の流れとお試しへのリンクを出さない" do
    Rails.env.stub(:production?, true) do
      ENV.delete("SIGNUP_ENABLED")
      visit
    end
    assert_response :success
    assert_select ".lp-fc-flow", count: 0
    assert_select "a[href^=?]", signup_path, count: 0
    assert_select "a.lp-btn-primary[href=?]", apply_path(type: "corporate"), text: "法人プランを申し込む"
  end
end
