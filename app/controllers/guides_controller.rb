# 現場の手引き(/guide)。検索から来た班長・隊長向けの記事の一覧と記事のページ(ログイン不要)。
# 見た目・ヘッダー・フッターは紹介ページ(LP)と同じ(layouts/landing)。記事の中身は GuideArticle の先頭。
# 見た人の数は、LP と同じ数え方(PageVisitCounting)で、一覧は「guide」、記事は「guide/<slug>」として数える
class GuidesController < ApplicationController
  allow_unauthenticated_access
  include PageVisitCounting
  layout "landing"
  count_page_visit :guide, only: :index
  after_action(only: :show) { count_page_visit(@article.visit_page) if @article }

  def index
    @articles = GuideArticle.all
  end

  def show
    @article = GuideArticle.find_by_slug(params[:slug])
    return if @article

    render file: Rails.public_path.join("404.html"), status: :not_found, layout: false, content_type: "text/html"
  end

  private

  # 紹介ページと同じく、LINE などのアプリ内ブラウザや古いスマホからも開けるようにする
  def modern_browser_required? = false

  def allowed_without_site? = true
end
