# 勤務の編集(早番・遅番など。SiteShift の先頭)。勤務を分ける・分けない、時刻・名前・数を変える。
# 変えられるのは、会社の管理者と、その現場の責任者(作り手の決め 9: 会社がお金を出し、現場のリーダーが使うサービス)。
# 現場のルール(SiteRulesController)と同じく、ログインした人が触れる現場(User#accessible_sites)の中からしか開けない。
# 会社の設定の現場の行から、今の現場でない現場も開ける(return_to で会社の設定へ戻る)。
# 使用中の現場を分けるときに消える時間割は、画面で数を見せて確かめる(SiteShiftSaving)
class SiteShiftsController < ApplicationController
  include SiteShiftSaving
  before_action :set_shift_site

  def edit
    load_form
  end

  def update
    if (error = save_site_shifts(@site))
      flash.now[:alert] = error
      load_form
      render :edit, status: :unprocessable_content
    else
      redirect_to return_path, notice: @site_shift_notice || "勤務は変わっていません。"
    end
  end

  private

  def set_shift_site
    @site = Current.user.accessible_sites.find(params[:site_id])
  end

  def load_form
    @shifts = @site.shift_list
    @split_impact = @site.split_shifts? ? { dates: [], slots: 0 } : @site.split_impact
    @return_to = return_path
  end

  def return_path
    url_from(params[:return_to]).presence || edit_site_shifts_path(@site)
  end
end
