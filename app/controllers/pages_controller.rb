# 利用規約・プライバシーポリシー・特定商取引法に基づく表記(ログイン不要の固定ページ)
class PagesController < ApplicationController
  allow_unauthenticated_access

  def terms; end
  def privacy; end
  def tokushoho; end

  private

  def allowed_without_site? = true
end
