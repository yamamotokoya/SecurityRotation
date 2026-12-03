# ログインしていない人が / を開いたときの紹介ページ(LP)。
# ログイン中の人は routes の振り分けで配置画面(rotations#show)へ行くので、ここには来ない。
# /event はイベント会社向けの紹介ページ(ROADMAP 2-20。2026-12-03)。画面の作り(部品・CSS)は / と同じで、
# 言葉と例だけをイベントの現場に替える。イベント版の動画のリンク先。ログインしていても開ける(数えはしない)
class LandingController < ApplicationController
  allow_unauthenticated_access
  include PageVisitCounting
  layout "landing"
  count_page_visit :landing, only: :show
  count_page_visit :event, only: :event

  def show; end

  def event; end

  private

  # 紹介ページは、LINE などのアプリ内ブラウザや古いスマホからも開けるようにする
  def modern_browser_required? = false

  def allowed_without_site? = true
end
