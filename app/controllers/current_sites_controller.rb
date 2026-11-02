# 操作する現場の切り替え(WorkDatesController と同じく、選んだ現場はセッションにだけ持つ)。
# 触れない現場を指定しても ApplicationController#set_site が使わないので、ここでも弾く。
class CurrentSitesController < ApplicationController
  def update
    site = Current.user.accessible_sites.find_by(id: params[:site_id])
    if site
      session[:site_id] = site.id
      redirect_back fallback_location: rotation_path, notice: "「#{site.name}」に切り替えました。"
    else
      redirect_back fallback_location: rotation_path, alert: "その現場は選べません。"
    end
  end
end
