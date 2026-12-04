# 申し込みの「来た元」(はじめて来たときの入口)を、申し込み1件ずつで見分けるための値(2026-12-02)。
# 販促を短い動画・SNS(X・Threads・Instagram・YouTube ショート・TikTok)に変えたので、どの入口から来た人が
# 申し込んだかを、運営者が申し込みの一覧(/numbers/signups)で見る。
#
# - 残す時: ログイン不要の公開ページ(PageVisitCounting を使うページ: 紹介ページ・/signup・/apply・
#   /for-company・現場の手引き・ひな形)を、はじめて開いたとき
# - 残す所: 見た人のブラウザの署名つき Cookie(COOKIE。有効期限 EXPIRES_IN)。「最初の1回」なので、
#   すでにあれば上書きしない。データベースには、申し込んだときにだけ写す
#   (個人の申し込み → Organization の first_touch_source・first_touch_page・first_touch_content。
#    法人の申し込み → CorporateApplication の同じ名前の列)
# - 来た元(source)の分け方は DailyPageVisit と同じ: リンクに utm_source があればそれ(utm_source_of で正規化)、
#   無ければ来る前のサイトの名前(source_of。よく知られたサイトだけ名前で、ほかは other_site)。
#   サイト内(internal)から来たときは残さない(次に外から来たときに残す)
# - 動画ごとの印(content)は、そのときのリンクに付いていた utm_content(DailyPageVisit.utm_content_of で正規化。
#   2026-12-04)。無い・決まりに合わないときは残さない。数字の画面の「動画ごと」の表で、申し込んだ数を数える。
#   すでに Cookie がある人(前に印なしで来た人など)は上書きしないので、あとから動画のリンクで来ても、その動画には数えない
# - ページ(page)は、はじめて開いたページの名前(DailyPageVisit の page と同じ。例: landing・guide/<slug>)
# - 残さないもの: IP アドレス・来る前のページの URL(路地・クエリ)・ブラウザの種類。
#   値は英数字と . _ - / だけ・短い長さに限る
# - 残さない人: DailyPageVisit と同じく、ロボット・ブラウザの先読み・GET 以外・ログインしている人
#   (count_page_visit が 200 以外・ログイン中を先に外す)
# - 法人の申し込みで Cookie が無いとき(ログインしたまま /apply を開いた個人プランの人など)は、
#   ログインしている会社の値を写す
# - 運営者の一覧での名前は DailyPageVisit.source_label。分からない(Cookie が無かった)ときは「不明」
module FirstTouch
  COOKIE = :first_touch
  EXPIRES_IN = 60.days
  UNKNOWN_LABEL = "不明"
  VALUE_FORMAT = %r{\A[a-z0-9._/-]{1,80}\z}

  module_function

  # はじめて来たときだけ Cookie に残す。すでにある・残さないときは何もしない
  def remember(page:, request:, cookies:)
    return if read(cookies)
    return unless DailyPageVisit.countable?(request)

    source = source_of(request)
    page = page.to_s
    return if source.nil? || !page.match?(VALUE_FORMAT)

    content = DailyPageVisit.utm_content_of(request.query_parameters["utm_content"]).presence
    value = { "source" => source, "page" => page, "content" => content }.compact
    cookies.signed[COOKIE] = { value: value.to_json, expires: EXPIRES_IN,
                               httponly: true, same_site: :lax }
  end

  # utm_source があればそれ、無ければ来る前のサイトの名前。サイト内なら nil
  def source_of(request)
    utm = DailyPageVisit.utm_source_of(request.query_parameters["utm_source"])
    return utm if utm.present?

    source = DailyPageVisit.source_of(request)
    source == DailyPageVisit::INTERNAL ? nil : source
  end

  # Cookie の中身({ source:, page:, content: })。無い・壊れているときは nil
  def read(cookies)
    data = JSON.parse(cookies.signed[COOKIE].to_s)
    source, page, content = data.values_at("source", "page", "content") if data.is_a?(Hash)
    return unless source.to_s.match?(VALUE_FORMAT)

    { source:, page: (page if page.to_s.match?(VALUE_FORMAT)), content: DailyPageVisit.utm_content_of(content).presence }
  rescue JSON::ParserError
    nil
  end

  # 申し込みに写す列の値
  def attributes(cookies)
    touch = read(cookies)
    touch ? { first_touch_source: touch[:source], first_touch_page: touch[:page], first_touch_content: touch[:content] } : {}
  end

  def source_label(source) = source.present? ? DailyPageVisit.source_label(source) : UNKNOWN_LABEL

  # 来た元に動画ごとの印を添えた名前(例: 「X / v3」)。印が無ければ来た元だけ
  def source_with_content_label(source, content)
    [ source_label(source), content.presence ].compact.join(" / ")
  end

  # はじめて開いたページの名前(運営者の一覧に出す)
  def page_label(page)
    case page.to_s
    when "" then nil
    when "landing" then "紹介ページ"
    when "event" then "イベント向けの紹介ページ"
    when "signup" then "申し込みの画面"
    when "apply" then "法人の申し込みの画面"
    when "for_company" then "会社に渡す1枚"
    when GuideArticle::INDEX_VISIT_PAGE then "現場の手引き（一覧）"
    when %r{\Aguide/} then "記事「#{GuideArticle.find_by_slug(page.delete_prefix('guide/'))&.title || page}」"
    when %r{\Atemplate/} then "ひな形「#{FreeTemplate.find_by_slug(page.delete_prefix('template/'))&.label || page}」"
    else page
    end
  end
end
