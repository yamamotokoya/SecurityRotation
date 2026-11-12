# トラブル報告へのコメントを書き足す・消す。くわしい仕様は TroubleReportComment の先頭。
# 書けるのは、その報告を見られる人(会社の管理者と、その現場の責任者)。消せるのは書いた本人だけ
class TroubleReportCommentsController < ApplicationController
  include TroubleReportAccess

  before_action :set_report

  def create
    @comment = @report.comments.new(params.require(:trouble_report_comment).permit(:body))
    @comment.write_author(Current.user)
    if @comment.save
      redirect_to trouble_report_path(@report, anchor: "comments"), notice: "コメントを書き足しました。"
    else
      @report.comments.reset
      render "trouble_reports/show", status: :unprocessable_entity
    end
  end

  def destroy
    comment = @report.comments.find(params[:id])
    unless comment.written_by?(Current.user)
      return redirect_to trouble_report_path(@report, anchor: "comments"), alert: "コメントを消せるのは、書いた人だけです。"
    end

    comment.destroy!
    redirect_to trouble_report_path(@report, anchor: "comments"), notice: "コメントを1件消しました。"
  end

  private

  def set_report
    @report = find_trouble_report(params[:trouble_report_id])
  end
end
