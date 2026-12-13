# 現場の追加・名前の変更・削除(会社の管理者だけ)
# 現場の行で始業・終業が9時間を超えたら「勤務を分けますか？」を出し、その場で分けられる(SiteShiftSaving)
class SitesController < ApplicationController
  include SiteShiftSaving
  before_action :require_admin
  before_action :set_site_record, only: %i[update destroy]

  def create
    unless Current.user.organization.can_add_site?
      return redirect_to organization_path,
        alert: "個人プランで使える現場は#{Organization::PERSONAL_SITE_LIMIT}つです。今の現場は今まで通り使えます。",
        flash: { plan_guide: "site" }
    end

    site = Current.user.organization.sites.new(params.expect(site: [ :name ]))
    if site.save
      Current.user.organization.name_after_first_site!(site)
      session[:site_id] = site.id
      redirect_to organization_path, notice: "現場「#{site.name}」を追加しました。画面の上の現場の切り替えで選べます。"
    else
      redirect_to organization_path, alert: "現場名を入れてください。"
    end
  end

  def update
    # 現場名と始業・終業(Site の先頭)。始業・終業を変えても、もう作ったローテーションの時刻は変えない
    unless @site.update(params.expect(site: %i[name start_time end_time]))
      return redirect_to organization_path, alert: @site.errors.full_messages.join("。")
    end

    notice = "現場「#{@site.name}」を変更しました。"
    if (error = save_site_shifts(@site))
      redirect_to organization_path, notice:, alert: error
    else
      redirect_to organization_path, notice: [ notice, @site_shift_notice ].compact.join
    end
  end

  # 中の配置場所・時間割・出勤などもすべて消える。会社の名簿のスタッフは残る
  def destroy
    @site.destroy_with_data!
    session.delete(:site_id) if session[:site_id] == @site.id
    redirect_to organization_path, notice: "現場「#{@site.name}」を削除しました。", status: :see_other
  end

  private

  def set_site_record
    @site = Current.user.organization.sites.find(params[:id])
  end

  def allowed_without_site? = true
end
