# 無料のひな形(エクセル)のダウンロード(ログイン不要。中身は FreeTemplate の先頭)。
# 画面は返さず、押すとファイルを渡す。ダウンロードした数は紹介ページと同じ数え方(PageVisitCounting)で、
# page「template/<slug>」として数える(ロボット・先読み・ログインしている人は数えない)
class TemplatesController < ApplicationController
  allow_unauthenticated_access
  include PageVisitCounting
  after_action(only: :show) { count_page_visit(@template.visit_page) if @template }

  def show
    @template = FreeTemplate.find_by_slug(params[:slug])
    unless @template
      return render file: Rails.public_path.join("404.html"), status: :not_found, layout: false, content_type: "text/html"
    end

    # 検索結果にファイルそのものを出さない(紹介するのは記事のほう)
    response.headers["X-Robots-Tag"] = "noindex"
    send_file @template.file_path, type: @template.content_type, disposition: "attachment", filename: @template.filename
    # 日本語の名前を読めない古いブラウザ向けの予備の名前は、Rails の既定(「?」に置き換え)ではなく英数字にする
    response.headers["Content-Disposition"] =
      %(attachment; filename="rotepon-#{@template.file}"; filename*=UTF-8''#{ERB::Util.url_encode(@template.filename)})
  end

  private

  # 紹介ページと同じく、LINE などのアプリ内ブラウザや古いスマホからも開けるようにする
  def modern_browser_required? = false

  def allowed_without_site? = true
end
