# 現場の追加・名前の変更・削除(会社の管理者だけ)
class SitesController < ApplicationController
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
      session[:site_id] = site.id
      redirect_to organization_path, notice: "現場「#{site.name}」を追加しました。画面の上の現場の切り替えで選べます。"
    else
      redirect_to organization_path, alert: "現場名を入れてください。"
    end
  end

  def update
    if @site.update(params.expect(site: [ :name ]))
      redirect_to organization_path, notice: "現場名を「#{@site.name}」に変更しました。"
    else
      redirect_to organization_path, alert: "現場名を入れてください。"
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
