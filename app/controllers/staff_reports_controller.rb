# スタッフからの報告の一覧(今の現場)と、受け付けのオン・オフ。くわしい仕様は StaffReport の先頭。
# 使えるのは、この現場を使えるログインした人(管理者と現場の責任者)。今の現場(Current.site)は
# ログインした人が触れる現場の中からしか選ばれず、報告は今の現場の分だけを探す(SiteScoped)ので、
# ほかの現場・ほかの会社の報告は見えない・変えられない。
class StaffReportsController < ApplicationController
  PER_PAGE = 50

  def index
    @site = Current.site
    @filter = params[:filter] == "unchecked" ? "unchecked" : "all"
    @unchecked_count = StaffReport.unchecked.count
    @total_count = StaffReport.count
    @page = [ params[:page].to_i, 1 ].max
    scope = @filter == "unchecked" ? StaffReport.unchecked : StaffReport.all
    @reports = scope.newest_first.includes(:trouble_reports).offset((@page - 1) * PER_PAGE).limit(PER_PAGE + 1).to_a
    @next_page = @reports.size > PER_PAGE
    @reports = @reports.first(PER_PAGE)
  end

  # 「確認した」の印を付ける・外す(checked=1 で付ける。それ以外は外す)
  def update
    report = StaffReport.find(params[:id])
    if params[:checked] == "1"
      report.check!(Current.user)
      notice = "確認したの印を付けました。"
    else
      report.uncheck!
      notice = "確認したの印を外しました。"
    end
    redirect_to staff_reports_path(list_params, anchor: "report-#{report.id}"), notice:
  end

  def destroy
    StaffReport.find(params[:id]).destroy!
    redirect_to staff_reports_path(list_params), notice: "報告を1件削除しました。"
  end

  # 受け付けのオン・オフ(enabled=1 でオン。それ以外はオフ)
  def acceptance
    enabled = params[:enabled] == "1"
    Current.site.update!(staff_reports_enabled: enabled)
    notice =
      if enabled
        "報告の受け付けを始めました。共有リンクの画面に「報告する」が出ます。"
      else
        "報告の受け付けを止めました。届いた報告は残ります。"
      end
    redirect_to staff_reports_path, notice:
  end

  private

  # 一覧に戻るときに、絞り込みとページをそのまま保つ
  def list_params
    { filter: (params[:filter] if params[:filter] == "unchecked"), page: (params[:page] if params[:page].to_i > 1) }.compact
  end
end
