# ログインしていない人が / を開いたときの紹介ページ(LP)。
# ログイン中の人は routes の振り分けで配置画面(rotations#show)へ行くので、ここには来ない
class LandingController < ApplicationController
  allow_unauthenticated_access
  include PageVisitCounting
  layout "landing"
  count_page_visit :landing, only: :show

  def show; end

  private

  # 紹介ページは、LINE などのアプリ内ブラウザや古いスマホからも開けるようにする
  def modern_browser_required? = false

  def allowed_without_site? = true
end
