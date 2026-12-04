require "test_helper"

# 運営者だけが見る数字の画面(FunnelsController の先頭)
class FunnelsControllerTest < ActionDispatch::IntegrationTest
  BROWSER = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

  test "ログインしていない人・運営者でない人には、画面が無いのと同じ 404 を返す" do
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :not_found

    sign_in_as users(:one)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :not_found
    get rotation_path, headers: { "User-Agent" => BROWSER }
    assert_select "a[href='#{funnel_path}']", count: 0
  end

  test "運営者は数字を見られ、上の帯に「数字」が出る" do
    users(:one).update!(operator: true)
    DailyPageVisit.create!(date: Date.current, page: "landing", source: "google", visitors: 100, views: 130)
    DailyPageVisit.create!(date: Date.current, page: "signup", source: "internal", visitors: 12, views: 15)
    sign_in_as users(:one)

    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :success
    assert_select "a.nav-link[href='#{funnel_path}']", text: "数字"
    assert_select ".funnel-step-count", text: /100/
    assert_select ".funnel-rate", text: /12%/
    assert_includes response.body, "割合より人数を見てください"
    assert_includes response.body, "Google"
  end

  test "動画ごと(utm_content)の表を出す。印が無ければ付け方を案内する" do
    users(:one).update!(operator: true)
    sign_in_as users(:one)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_includes response.body, "この期間に、utm_content の付いたリンクから来た人・申し込んだ人はいません"

    DailyPageVisit.create!(date: Date.current, page: "landing", source: "t.co", utm_source: "x", utm_content: "v3", visitors: 5, views: 6)
    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_select "#funnel-content", text: "動画ごと（utm_content）"
    assert_select ".funnel-table code", text: "v3"
    assert_includes response.body, "（X 5）"
  end

  test "サイト内から LP を開いた分は、来た元の表に出さず、回数だけ下に添える" do
    users(:one).update!(operator: true)
    DailyPageVisit.create!(date: Date.current, page: "landing", source: "direct", visitors: 3, views: 4)
    DailyPageVisit.create!(date: Date.current, page: "landing", source: "internal", visitors: 58, views: 62)
    sign_in_as users(:one)

    get funnel_path, headers: { "User-Agent" => BROWSER }
    assert_response :success
    assert_select ".funnel-table td", text: "サイト内", count: 0
    assert_includes response.body, "サイト内（ログイン画面やログアウトのあとなど）から開いた回数が62回"
    assert_includes response.body, "合計 <strong>3人</strong>"
  end

  test "期間を選べる。日付が逆でも並べ直す" do
    users(:one).update!(operator: true)
    sign_in_as users(:one)
    get funnel_path(period: "last_month"), headers: { "User-Agent" => BROWSER }
    assert_response :success
    assert_select ".funnel-preset-active", text: "先月"

    get funnel_path(from: Date.current.iso8601, to: (Date.current - 6).iso8601), headers: { "User-Agent" => BROWSER }
    assert_response :success
    assert_includes response.body, "（7日間）"
  end
end
