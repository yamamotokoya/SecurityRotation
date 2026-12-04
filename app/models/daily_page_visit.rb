# 紹介ページ(LP。/ と、イベント会社向けの /event)・個人の申し込みの画面(/signup)・法人の申し込みの画面(/apply)・
# 「会社に頼む」ための1枚(/for-company。page「for_company」)・
# 現場の手引き(/guide。一覧は page「guide」、記事は「guide/<slug>」。GuideArticle の先頭)を見た人と、
# 無料のひな形をダウンロードした人(page「template/<slug>」。FreeTemplate の先頭)の、
# 日ごとの集計。LP を直したときに効いたかを、運営者が数字の画面(Funnel)で確かめるために使う。
#
# 持つのは「日付・ページ・来た元・utm_source・utm_content ごとの人数と回数」だけ。1人ずつの記録
# (IP アドレス・ブラウザの種類・閲覧の履歴)はデータベースに残さない。
# - 人数(visitors): その日そのページをはじめて見た人の数。同じ人かどうかは VisitorMemory が
#   その日だけの値で見分ける(サーバーのメモリの中だけ。日付が変わったら捨てる)。
#   期間の人数は日ごとの人数の合計(同じ人が3日来れば3人)
# - 回数(views): 開かれた回数(同じ人が読み直しても1回ずつ数える)
# - 来た元(source): 来る前のサイトの名前。よく知られた検索サイト・SNS・メッセージ(KNOWN_SOURCES)
#   だけを名前で残し(例: google・yahoo・x.com・t.co・line.me)、それ以外のサイトはすべて
#   other_site(その他のサイト)にまとめる(会社の中のサイトの名前などを残さないため)。
#   路地(パス・クエリ)は残さない。Referer が無ければ direct(直接)、このサービスの中から来たら
#   internal(サイト内)
# - utm_source: リンクに付けた utm_source(例: ?utm_source=x)。英数字と . _ - だけ・40字まで。
#   それ以外の文字があれば other にまとめる。
#   紹介ページの申し込みのボタンは、来たときの utm_source を申し込みの画面・法人の申し込みの画面へ
#   引き継ぐ(LandingHelper)ので、その先の画面の人数も utm_source ごとに分けて見られる
# - utm_content: リンクに付けた動画ごとの印(例: ?utm_source=x&utm_content=v3。2026-12-04)。英数字と . _ - だけ・
#   UTM_CONTENT_MAX 字まで(大文字は小文字にそろえる)。それ以外の値は捨てて空(印なし)にする
#   (動画の印は自分で付けるものなので、おかしな値は数える意味が無い)。数字の画面の「動画ごと」の表に出す
#   (Funnel#content_rows)。紹介ページのボタンの先へは引き継がない(申し込みは FirstTouch で見る)
# - 共有リンクから(utm_source=share): スタッフ向けの共有リンクの画面の下の1行から来た人。
#   共有リンクの画面は Referer を送らない(no-referrer)ので、来た元は direct になる。数字の画面では
#   来た元の表で「共有リンクから」として直接と分けて出す(Funnel#top_sources)。リンクには共有リンクの
#   トークンなどは入れない
# - 行が際限なく増えないよう、1日1ページあたりの来た元・utm_source の種類はそれぞれ
#   MAX_KINDS_PER_DAY までにし、超えた新しいものは other_site・other にまとめる(utm_content は空にする)
# - 人数は、来た元が分かれても1日1回だけ数える(はじめて来たときの来た元に付く)
# - LP をサイト内(ログイン画面・ログアウトのあとなど、このサービスの画面)から開いたときは、
#   回数だけ数え、人数には入れない。外から新しく来た人ではなく、使っている人や運営者の行き来なので。
#   その日の「はじめて」も使わない(あとで同じ人が検索などから来たら、そこで1人と数える)。
#   申し込みの画面・法人の申し込みの画面は、LP から進むのが本来の道なので、サイト内からでも人数に入れる。
#   現場の手引きも、一覧や LP のフッターから記事へ進むのが本来の道なので、サイト内からでも人数に入れる。
#   ひな形のダウンロードも、記事から押すのが本来の道なので、サイト内からでも人数に入れる
# - 公式アカウント(X・Threads・Instagram・YouTube・TikTok)に載せるリンクには ?utm_source=x・threads・instagram・youtube・tiktok を付ける。
#   数字の画面では SNS_UTM_SOURCES の名前で分けて出す(Funnel#sns_rows)
#
# 数えないもの: ロボット(UA に bot・crawler・spider など)、ログインしている人、
# ブラウザの先読み(prefetch)、GET 以外、200 以外の返事。/up などは数える画面に入れていない。
# 数える処理が失敗しても、画面はそのまま出す(record は例外を外に出さない)
class DailyPageVisit < ApplicationRecord
  # 紹介ページ。「landing」は / (警備を前に出した、もとの紹介ページ)、「event」は /event (イベント会社向けの紹介ページ。
  # 2026-12-03。ROADMAP 2-20。言葉と例だけを替えた同じ作り)。数え方はどちらも同じ(サイト内から開いた分は人数に入れない)。
  # 数字の画面では、2つを合わせて「紹介ページを見た人」とし、ページ別にも分けて出す(Funnel の先頭)
  LANDING_PAGES = %w[landing event].freeze
  PAGES = (LANDING_PAGES + %w[signup apply for_company]).freeze
  # 登録なしで触れる見本(DemoSite の先頭)。「demo」は見本を始めた人、「demo_schedule」は見本で時間割を作った人、
  # 「demo_busy」は混み合いで断った回数。1回で1人と数える(DemoSite.count!。同じ人を見分けることはしない)
  DEMO_PAGES = %w[demo demo_schedule demo_busy].freeze
  DIRECT = "direct"
  INTERNAL = "internal"
  OTHER = "other"           # utm_source の「その他」
  OTHER_SITE = "other_site" # 来た元の「その他のサイト」
  SHARE_UTM_SOURCE = "share" # スタッフ向けの共有リンクの画面の下の1行に付ける utm_source
  MAX_KINDS_PER_DAY = 100
  UTM_CONTENT_MAX = 30
  # 名前で残す来た元。左が残す名前、右がホスト名(先頭の www. を外したもの)の決まり
  KNOWN_SOURCES = {
    "google" => /\A([a-z0-9-]+\.)*google\.(com|co\.jp|jp|[a-z]{2}|com?\.[a-z]{2})\z/,
    "yahoo" => /\A([a-z0-9-]+\.)*yahoo\.(com|co\.jp|jp)\z/,
    "bing.com" => /\A([a-z0-9-]+\.)*bing\.com\z/,
    "duckduckgo.com" => /\Aduckduckgo\.com\z/,
    "x.com" => /\A([a-z0-9-]+\.)*x\.com\z/,
    "t.co" => /\At\.co\z/,
    "twitter.com" => /\A([a-z0-9-]+\.)*twitter\.com\z/,
    "facebook.com" => /\A([a-z0-9-]+\.)*(facebook\.com|fb\.me)\z/,
    "instagram.com" => /\A([a-z0-9-]+\.)*instagram\.com\z/,
    "threads" => /\A([a-z0-9-]+\.)*threads\.(net|com)\z/,
    "line.me" => /\A([a-z0-9-]+\.)*line\.me\z/,
    "youtube.com" => /\A([a-z0-9-]+\.)*(youtube\.com|youtu\.be)\z/,
    "tiktok.com" => /\A([a-z0-9-]+\.)*tiktok\.com\z/,
    "linkedin.com" => /\A([a-z0-9-]+\.)*(linkedin\.com|lnkd\.in)\z/,
    "note.com" => /\Anote\.com\z/,
    "chatgpt.com" => /\A([a-z0-9-]+\.)*(chatgpt\.com|openai\.com)\z/,
    "perplexity.ai" => /\A([a-z0-9-]+\.)*perplexity\.ai\z/
  }.freeze
  # 公式アカウントのリンクに付ける utm_source と、数字の画面での名前
  SNS_UTM_SOURCES = { "x" => "X", "threads" => "Threads", "instagram" => "Instagram", "youtube" => "YouTube", "tiktok" => "TikTok" }.freeze

  SOURCE_LABELS = { DIRECT => "直接（ブックマーク・アプリなど）", INTERNAL => "サイト内", OTHER_SITE => "その他のサイト",
                    OTHER => "その他", SHARE_UTM_SOURCE => "共有リンクから", "google" => "Google", "yahoo" => "Yahoo!" }.merge(SNS_UTM_SOURCES).freeze
  BOT_PATTERN = /bot|crawl|spider|slurp|scrap|preview|fetch|monitor|headless|lighthouse|facebookexternalhit|
                 curl|wget|python|ruby|java\/|go-http|okhttp|axios|node-fetch|httpclient|libwww|uptime|pingdom/xi
  OWN_HOSTS = /(\A|\.)rotepon\.com\z/

  # 上限の案内を出した回数(page「limit/<場面>」)も、この表に回数だけ入れる(PlanGuide の先頭)
  validates :page, inclusion: { in: ->(_) { PAGES + DEMO_PAGES + GuideArticle.visit_pages + PlanGuide.visit_pages + FreeTemplate.visit_pages } }

  scope :between, ->(range) { where(date: range) }

  # 1回の閲覧を数える。数えないとき・失敗したときは何もしない(画面の表示は止めない)
  def self.record(page:, request:, date: Date.current)
    return unless countable?(request)

    source = capped(date, page, :source, source_of(request), OTHER_SITE)
    first = !uncounted_visitor?(page, source) &&
            VisitorMemory.first_visit_today?(page, request.remote_ip, request.user_agent, date:)
    utm_source = capped(date, page, :utm_source, utm_source_of(request.query_parameters["utm_source"]), OTHER)
    # 動画ごとの印(utm_content)は、紹介ページ(/・/event)だけで残す。ほかのページでは使わないので、
    # 外から印を大量に付けて送られても行が増えないようにする
    utm_content = if LANDING_PAGES.include?(page)
      capped(date, page, :utm_content, utm_content_of(request.query_parameters["utm_content"]), "")
    else
      ""
    end
    upsert({ date:, page:, source:, utm_source:, utm_content:, visitors: first ? 1 : 0, views: 1 },
           unique_by: :index_daily_page_visits_unique,
           on_duplicate: Arel.sql("visitors = visitors + excluded.visitors, views = views + 1"))
  rescue StandardError => e
    Rails.error.report(e, handled: true, context: { page: })
    nil
  end

  # 回数だけ数え、人数に入れない閲覧(紹介ページ〈/・/event〉をサイト内から開いたとき)
  def self.uncounted_visitor?(page, source) = LANDING_PAGES.include?(page) && source == INTERNAL

  def self.countable?(request)
    ua = request.user_agent.to_s
    return false if ua.blank? || ua.match?(BOT_PATTERN)
    return false unless request.get? && !request.head?

    !prefetch?(request)
  end

  # ブラウザ・Turbo の先読み(prefetch)のリクエストか
  def self.prefetch?(request)
    purpose = [ request.headers["Sec-Purpose"], request.headers["Purpose"], request.headers["X-Sec-Purpose"], request.headers["X-Moz"] ].join(" ")
    purpose.include?("prefetch")
  end

  # Referer から来た元の名前を決める(よく知られたサイトだけ名前で。ほかは「その他のサイト」)
  def self.source_of(request)
    referer = request.referer.to_s
    return DIRECT if referer.blank?

    host = URI.parse(referer).host.to_s.downcase.delete_prefix("www.")
    return OTHER_SITE unless host.match?(/\A[a-z0-9.-]{1,253}\z/)
    return INTERNAL if host == request.host.to_s.downcase || host.match?(OWN_HOSTS)

    KNOWN_SOURCES.find { |_name, pattern| host.match?(pattern) }&.first || OTHER_SITE
  rescue URI::InvalidURIError
    OTHER_SITE
  end

  # その日そのページで、まだ無い種類が MAX_KINDS_PER_DAY を超えるなら、まとめ先(fallback)にする
  def self.capped(date, page, column, value, fallback)
    return value if value.blank? || value == fallback

    scope = where(date:, page:)
    return value if scope.exists?(column => value)

    scope.distinct.count(column) >= MAX_KINDS_PER_DAY ? fallback : value
  end

  def self.utm_source_of(value)
    value = value.to_s.strip.downcase
    return "" if value.empty?

    value.match?(/\A[a-z0-9._-]{1,40}\z/) ? value : OTHER
  end

  # 動画ごとの印。決まりに合わなければ空(捨てる)
  def self.utm_content_of(value)
    value = value.to_s.strip.downcase
    value.match?(/\A[a-z0-9._-]{1,#{UTM_CONTENT_MAX}}\z/) ? value : ""
  end

  def self.source_label(source) = SOURCE_LABELS.fetch(source, source)
end
