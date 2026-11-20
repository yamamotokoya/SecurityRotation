# トラブル報告の画面(報告・コメント・写真)で共通の決まり。くわしい仕様は TroubleReport の先頭。
# - 使えるのは法人プラン・complimentary・お試し中の会社だけ。お試しのあとの個人プランは、一覧なら法人プランの案内を出し、
#   それ以外(書く・1件・コメント・写真)はサーバー側で止める
# - ただし、法人から個人に戻った会社・お試しが終わった会社の管理者は、削除だけはできる(案内の画面から。中身は見せない)
# - 報告は、ログインした人が見られる分(visible_to)からしか探さない。ほかの会社・担当でない現場の
#   報告は「見つからない」にする
module TroubleReportAccess
  extend ActiveSupport::Concern

  included do
    before_action :require_trouble_reports_plan
  end

  private

  def trouble_reports_allowed? = Current.user.organization.trouble_reports?

  def require_trouble_reports_plan
    return if trouble_reports_allowed?
    return if controller_name == "trouble_reports" && action_name == "destroy" && Current.user.admin?

    if request.get? && controller_name == "trouble_reports" && action_name == "index"
      # 法人のときに書いた報告が残っていれば、管理者には消す道を出す(区分・日時・現場だけ)
      @leftover_reports = Current.user.admin? ? visible_trouble_reports.newest_first.includes(:site).to_a : []
      render "trouble_reports/plan_guide"
    elsif controller_name == "trouble_report_photos"
      head :not_found
    else
      redirect_to trouble_reports_path
    end
  end

  def visible_trouble_reports = TroubleReport.visible_to(Current.user)

  def find_trouble_report(id) = visible_trouble_reports.find(id)
end
