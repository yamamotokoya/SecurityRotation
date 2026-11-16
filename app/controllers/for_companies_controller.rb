# 「会社に頼む」ための1枚(/for-company。ログイン不要)。個人で試した現場の責任者が、上司・営業所長・事務担当に
# 法人プランの導入を頼むとき、そのまま渡す(LINE やメールでリンクを送る・印刷する・PDF で保存する)ページ。
# 読むのはローテポンを知らない人なので、何をするサービスか・料金・支払い方・法人でできること・
# データがそのまま移ること・解約のしかた・申し込み方だけを短く書く。金額・人数は Organization の定数から出す。
# 見た目・ヘッダー・フッターは紹介ページ(LP)と同じ(layouts/landing)。印刷用の見た目は landing.css の @media print。
# 見た人の数は、LP と同じ数え方(PageVisitCounting)で「for_company」として数える。ログインしている人
# (頼む側の現場の責任者)は数えないので、数は主に、渡された側の人になる
class ForCompaniesController < ApplicationController
  allow_unauthenticated_access
  include PageVisitCounting
  layout "landing"
  count_page_visit :for_company, only: :show

  def show; end

  private

  # 紹介ページと同じく、LINE などのアプリ内ブラウザや古いスマホからも開けるようにする
  def modern_browser_required? = false

  def allowed_without_site? = true
end
