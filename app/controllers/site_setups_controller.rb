# 現場の登録(初めて使う人が、申し込みのすぐあとに開く画面。2026-11-28 作り手の声)。
# 現場名と、ふだんの始業・終業だけを決めて、最初の現場を作る(Site の先頭)。
# 会社にまだ現場が1つも無いときだけ使う。2つ目からの現場は、会社の設定の画面で足す。
# 始業・終業が9時間を超えたら、その場で「勤務を分けますか？」を出す(site_shifts_controller.js。保存は SiteShiftSaving)
class SiteSetupsController < ApplicationController
  include SiteShiftSaving
  before_action :require_admin
  before_action -> { redirect_to rotation_path if organization.sites.exists? }

  def new
    @site = organization.sites.new(start_time: Time.zone.parse(Site::DEFAULT_START), end_time: Time.zone.parse(Site::DEFAULT_END))
  end

  def create
    @site = organization.sites.new(params.expect(site: %i[name start_time end_time]))
    saved = Site.transaction do
      # 二重送信(2つのタブ・再読み込み)で現場が2つできないよう、会社を押さえてから確かめ直す
      organization.lock!
      next :exists if organization.sites.exists?
      next false unless @site.save(context: :setup)

      if (error = save_site_shifts(@site))
        @site.errors.add(:base, error)
        raise ActiveRecord::Rollback
      end

      # 申し込みのときの仮の会社名(Organization::UNNAMED)は、現場名にそろえる
      organization.name_after_first_site!(@site)
      true
    end
    return redirect_to(rotation_path) if saved == :exists
    # 勤務で保存できなかったとき(Rollback)は、現場もまだ作っていない
    return render(:new, status: :unprocessable_content) unless saved

    session[:site_id] = @site.id
    notice = "現場「#{@site.name}」を登録しました。"
    notice += "勤務を#{@site.shift_list.size}つに分けました。" if @site.split_shifts?
    if organization.in_trial?
      notice += "#{Organization.trial_label}（#{helpers.japanese_date_label(organization.trial_ends_at.to_date)}まで）は、" \
                "法人プランと同じく、すべての機能を無料で使えます。"
    end
    redirect_to rotation_path(anchor: "onboarding"), notice:
  end

  private

  def organization = Current.user.organization

  def allowed_without_site? = true
end
