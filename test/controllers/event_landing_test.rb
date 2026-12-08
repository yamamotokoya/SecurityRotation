require "test_helper"

# イベント会社向けの紹介ページ(/event。LandingController の先頭・ROADMAP 2-20)
class EventLandingTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

  setup { VisitorMemory.reset! }
  teardown { VisitorMemory.reset! }

  def visit(path, referer: nil)
    headers = { "User-Agent" => BROWSER }
    headers["Referer"] = referer if referer
    get path, headers:
  end

  test "ログインしていなくても開け、イベントの言葉で出す(canonical は /event)" do
    get "/event"
    assert_response :success
    assert_select "h1", text: /日替わりで人が入れ替わる現場の、配置と休憩回しを時間割に。/
    assert_select "section#features h2", text: "ローテポンでできること"
    assert_select "section#price h2", text: /無料で試せます/
    assert_select "section#modes h3", text: /持ち場はそのまま/
    assert_select "section#modes h3", text: /持ち場を回りながら/
    assert_select "meta[property='og:url'][content='https://app.rotepon.com/event']"
    assert_select "link[rel='canonical'][href='https://app.rotepon.com/event']"
    assert_select "meta[name='description'][content*='イベント']"
    # 料金の表は法人と無料の2つだけ。個人プランは注記にも出さない(2026-12-08 に新規受付を終了)
    assert_select ".lp-plans-two .lp-plan", count: 2
    assert_not_includes response.body, "個人プラン"
    assert_not_includes response.body, "月#{Organization::MONTHLY_PRICE_YEN}円"
    assert_includes response.body, "最大#{Organization.extended_total_label}無料"
  end

  test "警備・古い呼び方・言い切り・「1か月」を書かない" do
    get "/event"
    %w[警備 班長 隊員 ポスト 循環グループ 巡回順 最適 必ず 公平 1か月 AI自動配置].each do |word|
      assert_not_includes response.body, word
    end
  end

  test "見た人を page「event」で数え、はじめて開いたページとして残し、utm_source を申し込みへ引き継ぐ" do
    visit "/event?utm_source=tiktok", referer: "https://www.tiktok.com/@x"
    row = DailyPageVisit.find_by!(date: Date.current, page: "event")
    assert_equal [ "tiktok.com", "tiktok", 1, 1 ], [ row.source, row.utm_source, row.visitors, row.views ]
    assert_select ".lp-cta a[href='#{signup_path(utm_source: "tiktok")}']"
    assert_select ".lp-plans-cta-corp a[href='#{apply_path(type: "corporate", utm_source: "tiktok")}']"

    visit "/signup?utm_source=tiktok"
    cookies.delete("session_id")
    post signup_path, params: { signup: { email_address: "event@example.com", password: "password123", terms_agreed: "1", website: "" } },
                      headers: { "User-Agent" => BROWSER }
    organization = User.find_by!(email_address: "event@example.com").organization
    assert_equal [ "tiktok", "event" ], [ organization.first_touch_source, organization.first_touch_page ]
    assert_equal "イベント向けの紹介ページ", FirstTouch.page_label("event")
  end

  test "サイト内から開いた分は、紹介ページと同じく回数だけ数え、人数に入れない" do
    visit "/event", referer: "https://app.rotepon.com/session/new"
    row = DailyPageVisit.find_by!(date: Date.current, page: "event", source: "internal")
    assert_equal [ 0, 1 ], [ row.visitors, row.views ]
  end

  test "紹介ページのフッターから /event へ行け、sitemap にも出る" do
    get "/"
    assert_select ".lp-footer a[href='/event']", text: "イベントの現場の方へ"
    get "/sitemap.xml"
    assert_includes response.body, "<loc>https://app.rotepon.com/event</loc>"
  end

  test "法人で検討中の人にも、まずお試しを案内する(2026-12-08 案X)" do
    visit "/event"
    assert_select ".lp-plan-corp .lp-plan-trial", text: /法人で検討中の方も、まずは#{Organization.trial_label}の無料お試しから/
    assert_select ".lp-faq dt", text: /最初から法人プランを申し込んだほうがいいですか/
    assert_select ".lp-plans-cta-corp a[href='#{apply_path(type: "corporate")}']"
  end
end
