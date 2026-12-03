# 検索エンジン向けの robots.txt と sitemap.xml(ログイン不要)。
#
# 検索に出すのは、ログインしなくても見られる公開ページだけ(PUBLIC_PAGES):
# 紹介ページ(/)・イベント会社向けの紹介ページ(/event)・個人の申し込み(/signup。受け付けているときだけ)・法人の申し込み(/apply)・
# 「会社に頼む」ための1枚(/for-company)・
# 利用規約・プライバシーポリシー・特定商取引法に基づく表記。現場の手引き(/guide)の一覧と記事(GuideArticle の一覧から)。
# 出さないのは、ログインが要る画面すべてと、ログインなしでも検索に出してはいけない画面
# (スタッフ向けの共有リンク /s/…、申し込みの受付のあと、メールのリンクの先など)。
#
# - アドレスは、どのホスト名で開かれても本番の https://app.rotepon.com で書く(rotepon.com・www は app へ 301)
# - robots.txt は public/ に置かず、ここで返す。public/ のファイルには1年の cache-control が付き、
#   あとで直しても検索エンジンに古いものが残りうるため(ここでは1日)
# - sitemap の最終更新日(LAST_MODIFIED)は固定の日付。公開ページの中身を大きく直したら、ここの日付も直す。
#   現場の手引きは、記事ごとの更新日(GuideArticle#updated_on)。一覧はいちばん新しい記事の更新日
class SearchEnginesController < ApplicationController
  allow_unauthenticated_access
  # 現場も日付も使わない。ログイン中の人が開いてもセッションを読み書きせず、Set-Cookie を付けない
  # (応答は public で1日キャッシュするので、人ごとの cookie を混ぜない)
  skip_before_action :set_site, :set_work_date, :follow_running_night_shift
  before_action { request.session_options[:skip] = true }

  CANONICAL_HOST = "https://app.rotepon.com".freeze
  LAST_MODIFIED = Date.new(2026, 11, 14)
  # [道, 検索エンジンへの目安の重み, (あれば)そのページだけの最終更新日]。
  # /signup は受け付けているときだけ出す(sitemap_pages)
  PUBLIC_PAGES = [
    [ "/", "1.0" ],
    [ "/event", "0.8", Date.new(2026, 12, 3) ],
    [ "/signup", "0.8" ],
    [ "/apply", "0.6" ],
    [ "/for-company", "0.6", Date.new(2026, 11, 16) ],
    [ "/terms", "0.3" ],
    [ "/privacy", "0.3" ],
    [ "/tokushoho", "0.3" ]
  ].freeze
  # 検索エンジンに見に来てほしくない道(前から一致。/rotation は /rotation_groups も含む)。
  # 共有リンク(/s/)はここで止めない。止めると検索エンジンが画面の noindex(layouts/shared)を読めず、
  # どこかにリンクが貼られたときアドレスだけが検索に出ることがあるため、noindex に任せる
  DISALLOWED_PATHS = %w[
    /apply/thanks /numbers /help /session /passwords /email_verification /trial_mails
    /billing /stripe/ /organization /share_link /work_date /current_site
    /rotation /posts /staffs /staff_reports /ng_pairs /qualifications /onboarding /day_templates
    /records /day_notes /schedule_slots /site_rule /trouble_reports /rails/ /letter_opener /up /demo
  ].freeze

  def robots
    expires_in 1.day, public: true
    lines = [ "User-agent: *", "Allow: /", *DISALLOWED_PATHS.map { |path| "Disallow: #{path}" }, "",
              "Sitemap: #{CANONICAL_HOST}/sitemap.xml" ]
    render plain: lines.join("\n") + "\n", content_type: "text/plain"
  end

  def sitemap
    expires_in 1.day, public: true
    @pages = sitemap_pages
    render formats: :xml, content_type: "application/xml", layout: false
  end

  def self.canonical_url(path) = "#{CANONICAL_HOST}#{path}"

  private

  # [道, 重み, 最終更新日]
  def sitemap_pages
    pages = PUBLIC_PAGES.reject { |path, _| path == "/signup" && !signup_enabled? }
                        .map { |path, priority, modified| [ path, priority, modified || LAST_MODIFIED ] }
    guides = [ [ "/guide", "0.7", GuideArticle.last_updated_on ],
               *GuideArticle.all.map { |article| [ article.path, "0.7", article.updated_on ] } ]
    pages + guides
  end

  def modern_browser_required? = false

  def allowed_without_site? = true
end
