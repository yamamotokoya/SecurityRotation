require "test_helper"
require "minitest/mock"

# 検索エンジン向けの robots.txt・sitemap.xml と、公開ページの canonical(SearchEnginesController の先頭)
class SearchEnginesControllerTest < ActionDispatch::IntegrationTest
  PUBLIC_URLS = %w[/ /event /signup /apply /for-company /terms /privacy /tokushoho /guide /guide/staff-evaluation-record /guide/consecutive-work-overtime /guide/leader-day-off-handover /guide/labor-law-break /guide/psychological-safety /guide/near-miss-heinrich /guide/staff-stage-leadership /guide/break-comparison /guide/vigilance-rotation /guide/queue-management /guide/regular-customer-distance /guide/customer-filming-staff /guide/customer-harassment-law /guide/guard-trouble-law /guide/new-staff-briefing /guide/break-balance /guide/placement-chart /guide/support-staff-placement /guide/break-rotation].map { |path| "https://app.rotepon.com#{path}" }

  test "robots.txt: 公開ページは許可し、共有リンク・管理画面・数字・使い方は止め、sitemap を知らせる" do
    get "/robots.txt"
    assert_response :success
    assert_equal "text/plain", response.media_type
    lines = response.body.lines.map(&:strip)
    assert_includes lines, "User-agent: *"
    assert_includes lines, "Allow: /"
    assert_includes lines, "Sitemap: https://app.rotepon.com/sitemap.xml"
    %w[/numbers /help /trouble_reports /rotation /staffs /posts /organization /billing /records /session /apply/thanks].each do |path|
      assert_includes lines, "Disallow: #{path}", path
    end
    # 共有リンクは止めず、画面の noindex に任せる(止めると noindex が読まれない)
    assert_not_includes lines, "Disallow: /s/"
    # 公開ページは、どの Disallow にも前から一致しない(/apply/thanks は /apply を止めない)
    disallowed = lines.grep(/\ADisallow:/).map { |line| line.delete_prefix("Disallow:").strip }
    %w[/ /signup /apply /for-company /terms /privacy /tokushoho /guide /guide/staff-evaluation-record /guide/consecutive-work-overtime /guide/leader-day-off-handover /guide/labor-law-break /guide/psychological-safety /guide/near-miss-heinrich /guide/staff-stage-leadership /guide/break-comparison /guide/vigilance-rotation /guide/queue-management /guide/regular-customer-distance /guide/customer-filming-staff /guide/customer-harassment-law /guide/guard-trouble-law /guide/new-staff-briefing /guide/break-balance /guide/placement-chart /guide/support-staff-placement /guide/break-rotation].each do |path|
      assert disallowed.none? { |rule| path.start_with?(rule) }, path
    end
  end

  test "sitemap.xml: 公開ページだけを本番のアドレスで出す" do
    get "/sitemap.xml"
    assert_response :success
    assert_equal "application/xml", response.media_type
    xml = Nokogiri::XML(response.body)
    xml.remove_namespaces!
    locs = xml.xpath("//url/loc").map(&:text)
    assert_equal PUBLIC_URLS, locs
    lastmods = xml.xpath("//url").to_h { |url| [ url.at_xpath("loc").text, url.at_xpath("lastmod").text ] }
    for_company = "https://app.rotepon.com/for-company"
    event = "https://app.rotepon.com/event"
    assert_equal [ "2026-11-14" ], lastmods.except(for_company, event, *PUBLIC_URLS.last(20)).values.uniq
    assert_equal "2026-11-16", lastmods[for_company]
    assert_equal "2026-12-03", lastmods[event]
    # 現場の手引きは記事の更新日(一覧はいちばん新しい記事の更新日)
    article = GuideArticle.find_by_slug("break-rotation")
    assert_equal article.updated_on.iso8601, lastmods["https://app.rotepon.com/guide/break-rotation"]
    placement = GuideArticle.find_by_slug("support-staff-placement")
    assert_equal placement.updated_on.iso8601, lastmods["https://app.rotepon.com/guide/support-staff-placement"]
    balance = GuideArticle.find_by_slug("break-balance")
    assert_equal balance.updated_on.iso8601, lastmods["https://app.rotepon.com/guide/break-balance"]
    briefing = GuideArticle.find_by_slug("new-staff-briefing")
    assert_equal briefing.updated_on.iso8601, lastmods["https://app.rotepon.com/guide/new-staff-briefing"]
    chart = GuideArticle.find_by_slug("placement-chart")
    assert_equal chart.updated_on.iso8601, lastmods["https://app.rotepon.com/guide/placement-chart"]
    assert_equal GuideArticle.last_updated_on.iso8601, lastmods["https://app.rotepon.com/guide"]
    %w[/s/ /numbers /help /login /session /rotation /trouble_reports /apply/thanks].each do |path|
      assert locs.none? { |loc| loc.include?(path) }, path
    end
  end

  test "sitemap.xml: 個人の申し込みを閉じている間は /signup を出さない" do
    Rails.env.stub(:production?, true) do
      get "/sitemap.xml"
    end
    assert_response :success
    assert_not_includes response.body, "/signup"
    assert_includes response.body, "https://app.rotepon.com/apply"
  end

  test "公開ページは本番のアドレスの canonical と説明を持つ" do
    { "/" => "https://app.rotepon.com/", "/terms" => "https://app.rotepon.com/terms",
      "/privacy" => "https://app.rotepon.com/privacy", "/tokushoho" => "https://app.rotepon.com/tokushoho",
      "/signup?utm_source=share" => "https://app.rotepon.com/signup",
      "/apply?type=corporate" => "https://app.rotepon.com/apply",
      "/guide" => "https://app.rotepon.com/guide",
      "/for-company?utm_source=line" => "https://app.rotepon.com/for-company",
      "/guide/break-rotation?utm_source=x" => "https://app.rotepon.com/guide/break-rotation" }.each do |path, canonical|
      get path
      assert_response :success, path
      assert_select "link[rel=canonical][href=?]", canonical, { count: 1 }, path
      assert_select "meta[name=description][content]", { count: 1 }, path
    end
  end

  test "ログインが要る画面・共有リンクの画面には canonical を付けない(共有リンクは noindex)" do
    work_day = WorkDay.for(Date.current).tap(&:issue_share_token!)
    get shared_schedule_path(work_day.share_token)
    assert_select "link[rel=canonical]", false
    assert_select "meta[name=robots][content=?]", "noindex, nofollow"

    sign_in_as users(:one)
    get rotation_path
    assert_select "link[rel=canonical]", false
  end

  test "ログイン中に robots.txt を開いても、セッションの cookie を付けない(1日 public でキャッシュするため)" do
    sign_in_as users(:one)
    get "/robots.txt"
    assert_response :success
    assert_nil response.headers["Set-Cookie"]
    assert_match "public", response.headers["Cache-Control"]
  end
end
