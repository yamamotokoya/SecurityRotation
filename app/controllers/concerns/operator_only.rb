# 運営者(users.operator。印は rake の users:operator で付ける)だけが開ける画面。
# ログインしていない人・運営者でない人には、画面が無いのと同じ「見つからない」(404)を返す
module OperatorOnly
  extend ActiveSupport::Concern

  included do
    allow_unauthenticated_access
    before_action :require_operator
  end

  private

  def require_operator
    return if authenticated? && Current.user.operator?

    render file: Rails.public_path.join("404.html"), status: :not_found, layout: false, content_type: "text/html"
  end

  def allowed_without_site? = true
end
