require "test_helper"
require "minitest/mock"

# 紹介ページ・申し込みの画面を見た人の数え方(DailyPageVisit・VisitorMemory の先頭)
class PageVisitCountingTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

  setup { VisitorMemory.reset! }
  teardown { VisitorMemory.reset! }

  def visit(path, ua: BROWSER, ip: "203.0.113.9", referer: nil)
    headers = { "User-Agent" => ua, "REMOTE_ADDR" => ip }
    headers["Referer"] = referer if referer
    get path, headers:
  end

  def landing_row = DailyPageVisit.find_by(date: Date.current, page: "landing", source: "direct", utm_source: "")

  test "LP を見ると、その日の人数と回数を数える" do
    visit "/"
    assert_response :success
    assert_equal [ 1, 1 ], [ landing_row.visitors, landing_row.views ]
  end

  test "同じ人が同じ日に何度見ても1人。回数は増える。別の人は別に数える" do
    3.times { visit "/" }
    visit "/", ip: "198.51.100.20"
    assert_equal [ 2, 4 ], [ landing_row.visitors, landing_row.views ]
  end

  test "日付が変わったら、同じ人でも別の人として数え、前の日の覚え書きは捨てる" do
    visit "/"
    travel 1.day do
      visit "/"
      assert_equal Date.current, VisitorMemory.remembered_date
      assert_equal 1, VisitorMemory.remembered_count
    end
    assert_equal [ 1, 1 ], DailyPageVisit.where(page: "landing").order(:date).pluck(:visitors)
  end

  test "ロボット・UA の無い閲覧・先読み・ログイン中の人は数えない" do
    visit "/", ua: "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"
    visit "/", ua: "facebookexternalhit/1.1"
    visit "/", ua: "curl/8.4.0"
    get "/", headers: { "REMOTE_ADDR" => "203.0.113.9" }
    get "/", headers: { "User-Agent" => BROWSER, "Sec-Purpose" => "prefetch" }
    get "/up", headers: { "User-Agent" => BROWSER }
    assert_equal 0, DailyPageVisit.count

    sign_in_as users(:one)
    visit "/apply"
    assert_response :success
    assert_equal 0, DailyPageVisit.count
  end

  test "来た元は Referer のホスト名だけ。utm_source で分ける" do
    visit "/?utm_source=X&utm_campaign=secret", referer: "https://www.google.com/search?q=%E8%AD%A6%E5%82%99+%E3%82%B7%E3%83%95%E3%83%88"
    visit "/", ip: "198.51.100.2", referer: "https://t.co/abcdef?x=1"
    visit "/", ip: "198.51.100.3", referer: "https://app.rotepon.com/signup"
    visit "/?utm_source=%E6%97%A5%E6%9C%AC", ip: "198.51.100.4"

    rows = DailyPageVisit.order(:id).pluck(:source, :utm_source)
    assert_equal [ %w[google x], [ "t.co", "" ], [ "internal", "" ], %w[direct other] ], rows
    refute DailyPageVisit.where("source LIKE ? OR source LIKE ?", "%/%", "%?%").exists?
  end

  test "動画ごとの印(utm_content)で分けて数える。決まりに合わない値は捨てて空にする" do
    visit "/?utm_source=x&utm_content=V3", referer: "https://t.co/abc"
    visit "/?utm_source=x&utm_content=v3", ip: "198.51.100.2", referer: "https://t.co/abc"
    visit "/?utm_source=x&utm_content=event1", ip: "198.51.100.3", referer: "https://t.co/abc"
    visit "/?utm_source=x&utm_content=%E5%8B%95%E7%94%BB", ip: "198.51.100.4", referer: "https://t.co/abc"
    visit "/?utm_source=x&utm_content=#{'a' * 31}", ip: "198.51.100.5", referer: "https://t.co/abc"

    assert_equal({ "v3" => 2, "event1" => 1, "" => 2 },
                 DailyPageVisit.where(page: "landing", utm_source: "x").group(:utm_content).sum(:visitors))
    assert_equal "v3", DailyPageVisit.utm_content_of(" v3 ")
    assert_equal "", DailyPageVisit.utm_content_of("v3?x=1")
  end

  test "動画ごとの印は紹介ページだけで残し、ほかのページでは空にする(外から大量に付けられても行が増えない)" do
    visit "/event?utm_source=x&utm_content=v3", referer: "https://t.co/abc"
    visit "/signup?utm_source=x&utm_content=v3", ip: "198.51.100.2", referer: "https://t.co/abc"

    assert_equal [ "v3" ], DailyPageVisit.where(page: "event").pluck(:utm_content)
    assert_equal [ "" ], DailyPageVisit.where(page: "signup").pluck(:utm_content).uniq
  end

  test "よく知られたサイトだけ名前で残し、ほかは「その他のサイト」にまとめる" do
    {
      "https://www.google.co.jp/" => "google", "https://search.yahoo.co.jp/search?p=x" => "yahoo",
      "https://l.facebook.com/l.php?u=x" => "facebook.com", "https://lm.instagram.com/" => "instagram.com",
      "https://line.me/R/abc" => "line.me", "https://m.youtube.com/watch?v=1" => "youtube.com",
      "https://intra.example-keibi.co.jp/board/123" => "other_site", "https://notgoogle.com/" => "other_site",
      "https://google.com.evil.example/" => "other_site", "not a url" => "other_site"
    }.each_with_index do |(referer, expected), i|
      visit "/", ip: "198.51.100.#{i + 1}", referer: referer
      assert_equal expected, DailyPageVisit.order(:id).last.source, referer
      DailyPageVisit.delete_all
    end
  end

  test "1日1ページの utm_source の種類が上限を超えたら「その他」にまとめる" do
    stub_const_kinds(3) do
      5.times { |i| visit "/?utm_source=camp#{i}", ip: "198.51.100.#{i + 1}" }
      visit "/?utm_source=camp0", ip: "198.51.100.9"
    end
    assert_equal({ "camp0" => 2, "camp1" => 1, "camp2" => 1, "other" => 2 },
                 DailyPageVisit.where(page: "landing").group(:utm_source).sum(:views))
    assert_operator DailyPageVisit.count, :<=, 4
  end

  test "1日1ページの来た元の種類が上限を超えたら「その他のサイト」にまとめる" do
    stub_const_kinds(2) do
      [ "https://t.co/a", "https://line.me/b", "https://x.com/c" ].each_with_index do |referer, i|
        visit "/", ip: "198.51.100.#{i + 1}", referer: referer
      end
    end
    assert_equal %w[line.me other_site t.co], DailyPageVisit.distinct.pluck(:source).sort
  end

  test "LP をサイト内から開いたときは回数だけ数え、人数に入れない。あとで外から来たら1人と数える" do
    visit "/", referer: "https://app.rotepon.com/session/new"
    visit "/", referer: "https://rotepon.com/terms"
    internal = DailyPageVisit.find_by(page: "landing", source: "internal")
    assert_equal [ 0, 2 ], [ internal.visitors, internal.views ]

    visit "/", referer: "https://www.google.co.jp/"
    assert_equal 1, DailyPageVisit.find_by(page: "landing", source: "google").visitors
  end

  test "申し込みの画面は、LP から(サイト内から)進んだ人も人数に入れる" do
    visit "/signup", referer: "https://app.rotepon.com/"
    visit "/apply", referer: "https://app.rotepon.com/"
    assert_equal({ "signup" => 1, "apply" => 1 }, DailyPageVisit.where(source: "internal").group(:page).sum(:visitors))
  end

  test "申し込みの画面・法人の申し込みの画面も数える" do
    visit "/signup"
    visit "/apply"
    assert_equal({ "signup" => 1, "apply" => 1 }, DailyPageVisit.group(:page).sum(:visitors))
  end

  test "IP アドレスとブラウザの種類はデータベースのどこにも残らない" do
    visit "/", ip: "203.0.113.77", referer: "https://line.me/R/abc"
    visit "/signup", ip: "203.0.113.77"
    assert DailyPageVisit.exists?

    conn = ActiveRecord::Base.connection
    dump = conn.tables.flat_map { |t| conn.select_rows("SELECT * FROM #{conn.quote_table_name(t)}") }.flatten.join("\n")
    refute_includes dump, "203.0.113.77"
    refute_includes dump, "iPhone OS 18_0"
    assert_equal %w[date id page source utm_content utm_source views visitors], DailyPageVisit.column_names.sort
  end

  test "日付の変わり目に古い日付の閲覧が届いても、覚え書きを前の日に戻さず「はじめて」として数える" do
    today = Date.current
    assert VisitorMemory.first_visit_today?("landing", "203.0.113.1", "UA", date: today)
    assert VisitorMemory.first_visit_today?("landing", "203.0.113.2", "UA", date: today - 1)
    assert VisitorMemory.first_visit_today?("landing", "203.0.113.2", "UA", date: today - 1)
    assert_equal today, VisitorMemory.remembered_date
    refute VisitorMemory.first_visit_today?("landing", "203.0.113.1", "UA", date: today)
  end

  test "数える処理が失敗しても LP は出る" do
    failing = ->(*) { raise ActiveRecord::StatementInvalid, "database is locked" }
    DailyPageVisit.stub(:upsert, failing) do
      visit "/"
    end
    assert_response :success
    assert_select "h1"

    VisitorMemory.stub(:first_visit_today?, failing) do
      visit "/signup"
    end
    assert_response :success
  end

  test "数えるための Cookie は付けない(付くのは今までのセッションの Cookie と、申し込みの来た元の Cookie だけ)" do
    visit "/"
    names = Array(response.headers["Set-Cookie"]).flat_map { |c| c.to_s.split("\n") }.map { |c| c.split("=", 2).first }
    # first_touch は人数を数えるためではなく、申し込みに来た元を写すため(FirstTouch の先頭)
    assert_equal [], names - [ "_security_rotation_session", "first_touch" ]
  end

  private

  def stub_const_kinds(value)
    original = DailyPageVisit::MAX_KINDS_PER_DAY
    DailyPageVisit.send(:remove_const, :MAX_KINDS_PER_DAY)
    DailyPageVisit.const_set(:MAX_KINDS_PER_DAY, value)
    yield
  ensure
    DailyPageVisit.send(:remove_const, :MAX_KINDS_PER_DAY)
    DailyPageVisit.const_set(:MAX_KINDS_PER_DAY, original)
  end

  test "共有リンクの画面の下の1行から来た人を「共有リンクから」と数え、申し込みの画面まで分けて追える" do
    work_day = WorkDay.for(Date.current).tap(&:issue_share_token!)
    get shared_schedule_path(work_day.share_token), headers: { "User-Agent" => BROWSER }
    link = css_select(".shared-footer a").first["href"]
    assert_not_includes link, work_day.share_token

    # 共有リンクの画面は no-referrer なので、Referer なしで LP に来る
    visit URI.parse(link).request_uri
    assert_response :success
    row = DailyPageVisit.find_by!(page: "landing")
    assert_equal [ "direct", "share", 1 ], [ row.source, row.utm_source, row.visitors ]

    # LP の申し込みのボタンは utm_source=share を引き継ぐ(ほかの値・変な値は付けない)
    assert_select "a[href=?]", signup_path(utm_source: "share")
    assert_select "a[href=?]", apply_path(type: "corporate", utm_source: "share")
    visit signup_path(utm_source: "share"), referer: "http://www.example.com/?utm_source=share"
    visit apply_path(type: "corporate", utm_source: "share"), referer: "http://www.example.com/?utm_source=share"
    # 印の無い人は別に数える
    visit "/", ip: "198.51.100.50"

    funnel = Funnel.new(Date.current..Date.current)
    assert_equal [ 1, 1, 1 ], funnel.share_steps.map(&:count)
    assert_equal [ nil, 100, 100 ], funnel.share_steps.map(&:rate)
    assert_equal({ "share" => 1, "direct" => 1 }, funnel.top_sources.to_h { |source, visitors, _| [ source, visitors ] })

    users(:one).update!(operator: true)
    sign_in_as users(:one)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_select "#funnel-share"
    assert_select ".funnel-table td", text: "共有リンクから"
  end

  test "LP の申し込みのボタンは、印が無い・変な値のときは何も付けない" do
    visit "/?utm_source=%E6%97%A5%E6%9C%AC"
    assert_select "a[href=?]", signup_path
    assert_select "a[href*='utm_source']", false
  end
end
