require "test_helper"
require "minitest/mock"

# 現場の手引き(/guide)の一覧と記事(GuidesController・GuideArticle の先頭)
class GuidesControllerTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
  ARTICLE = GuideArticle.find_by_slug("break-rotation")

  setup { VisitorMemory.reset! }
  teardown { VisitorMemory.reset! }

  def visit(path, ip: "203.0.113.9", referer: nil)
    headers = { "User-Agent" => BROWSER, "REMOTE_ADDR" => ip }
    headers["Referer"] = referer if referer
    get path, headers:
  end

  test "一覧: ログインなしで開け、記事へのリンク・canonical・説明がある" do
    visit "/guide"
    assert_response :success
    assert_select "h1", "現場の手引き"
    assert_select "a[href=?]", "/guide/break-rotation", text: ARTICLE.title
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide", count: 1
    assert_select "meta[property='og:url'][content=?]", "https://app.rotepon.com/guide"
    assert_select "meta[name=description][content]", count: 1
  end

  test "記事: 題名・説明・canonical・構造化データを持ち、下に申し込みのボタンがある" do
    visit "/guide/break-rotation"
    assert_response :success
    assert_select "title", "#{ARTICLE.title} | ローテポン"
    assert_select "h1", ARTICLE.title
    assert_select "meta[name=description][content=?]", ARTICLE.description
    assert_select "link[rel=canonical][href=?]", "https://app.rotepon.com/guide/break-rotation", count: 1
    assert_select "meta[property='og:type'][content=article]"

    data = css_select("script[type='application/ld+json']").map { |node| JSON.parse(node.text) }
    article = data.find { |item| item["@type"] == "Article" }
    assert_equal [ ARTICLE.title, ARTICLE.updated_on.iso8601, "https://app.rotepon.com/guide/break-rotation" ],
                 article.values_at("headline", "dateModified", "mainEntityOfPage")

    # オレンジのボタンは1つだけ(申し込み)
    assert_select "a.lp-btn-primary", count: 1
    assert_select "a.lp-btn-primary[href=?]", signup_path, text: "#{Organization::TRIAL_DAYS}日間無料で試す"
    # 本文の言葉の決まり
    body = css_select(".lp-prose").text
    %w[最適 必ず 公平 隊員 ポスト 循環グループ 巡回順].each { |word| assert_not_includes body, word, word }
    assert_no_match(/手で(?!す)/, body) # 「手で〜」ではなく「手動で〜」(「作り手です」は除く)
  end

  test "記事: 個人の申し込みを閉じているあいだは、紹介ページと同じく法人の申し込みへ案内する" do
    Rails.env.stub(:production?, true) do
      visit "/guide/break-rotation"
    end
    assert_response :success
    assert_select "a.lp-btn-primary[href=?]", apply_path(type: "corporate"), text: "法人プランの申し込み"
    assert_select "a[href=?]", signup_path, count: 0
    assert_not_includes response.body, "日間、無料で体験"
  end

  test "記事: 来たときの utm_source を申し込みのボタンへ引き継ぐ" do
    visit "/guide/break-rotation?utm_source=x"
    assert_select "a.lp-btn-primary[href=?]", signup_path(utm_source: "x")
  end

  test "無い記事は 404" do
    visit "/guide/no-such-article"
    assert_response :not_found
    assert_equal 0, DailyPageVisit.count
  end

  test "一覧と記事を、記事ごとに分けて数える(ログイン中・ロボットは数えない)" do
    visit "/guide"
    visit "/guide/break-rotation", referer: "https://www.google.co.jp/"
    visit "/guide/break-rotation", referer: "https://www.google.co.jp/"
    visit "/guide/break-rotation", ip: "198.51.100.7", referer: "https://app.rotepon.com/guide"
    get "/guide/break-rotation", headers: { "User-Agent" => "Mozilla/5.0 (compatible; Googlebot/2.1)" }

    assert_equal({ "guide" => 1, "guide/break-rotation" => 2 }, DailyPageVisit.group(:page).sum(:visitors))
    assert_equal({ "guide" => 1, "guide/break-rotation" => 3 }, DailyPageVisit.group(:page).sum(:views))

    sign_in_as users(:one)
    assert_no_difference -> { DailyPageVisit.sum(:views) } do
      visit "/guide/break-rotation"
    end
    assert_response :success
  end

  test "数字の画面に、記事ごとの人数と検索から来た人が出る" do
    visit "/guide/break-rotation", referer: "https://www.google.co.jp/"
    visit "/guide/break-rotation", ip: "198.51.100.8"

    rows = Funnel.new(Date.current..Date.current).guide_rows
    assert_equal [ "記事の一覧", ARTICLE.title ], rows.map(&:label)
    assert_equal [ [ 0, 0, 0 ], [ 2, 2, 1 ] ], rows.map { |row| [ row.visitors, row.views, row.search_visitors ] }

    users(:one).update!(operator: true)
    sign_in_as users(:one)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :success
    assert_select "#funnel-guide ~ div a[href=?]", "/guide/break-rotation", text: ARTICLE.title
  end

  test "紹介ページ・記事のフッターに、現場の手引きと公式アカウントへのリンクがある" do
    [ "/", "/guide", "/guide/break-rotation" ].each do |path|
      visit path
      assert_select ".lp-footer a[href=?]", "/guide", { count: 1 }, path
      { "X" => "https://x.com/rotepon_jp", "Threads" => "https://www.threads.com/@rotepon_jp",
        "Instagram" => "https://www.instagram.com/rotepon_jp" }.each do |name, url|
        assert_select ".lp-footer a[href=?][target=_blank][rel=noopener]", url, { text: name, count: 1 }, path
      end
      organization = css_select("script[type='application/ld+json']").map { |node| JSON.parse(node.text) }
                       .find { |item| item["@type"] == "Organization" }
      assert_equal LandingHelper::SOCIAL_ACCOUNTS.map(&:last), organization["sameAs"], path
    end
  end
end
