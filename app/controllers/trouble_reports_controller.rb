# トラブル報告の一覧・書く・1件の画面・確認の印・削除。くわしい仕様は TroubleReport の先頭。
# - 一覧は、ログインした人が見られる現場の分をまとめて新しい順に出す(今の現場では絞らない)
# - 書くのは、書く画面を開いたときの現場(上の帯の「現場」)の分。隠し欄で送られた現場が、
#   その人の使える現場かを確かめてから保存する
# - 確認の印と削除は、会社の管理者だけ
class TroubleReportsController < ApplicationController
  include TroubleReportAccess

  PER_PAGE = 30

  before_action :set_report, only: %i[show update destroy]
  before_action :require_admin_for_report, only: %i[update destroy]

  def index
    @sites = Current.user.accessible_sites.order(:id).to_a
    @site_filter = @sites.find { |site| site.id == params[:site_id].to_i }
    @filter = params[:filter] == "unchecked" ? "unchecked" : "all"
    scope = visible_trouble_reports
    scope = scope.where(site: @site_filter) if @site_filter
    @total_count = scope.count
    @unchecked_count = scope.unchecked.count
    scope = scope.unchecked if @filter == "unchecked"
    @page = [ params[:page].to_i, 1 ].max
    @reports = scope.newest_first.includes(:site, :photos_attachments)
      .select("trouble_reports.*, (SELECT COUNT(*) FROM trouble_report_comments c WHERE c.trouble_report_id = trouble_reports.id) AS comments_count")
      .offset((@page - 1) * PER_PAGE).limit(PER_PAGE + 1).to_a
    @next_page = @reports.size > PER_PAGE
    @reports = @reports.first(PER_PAGE)
  end

  def new
    @site = Current.site
    @report = TroubleReport.new(site: @site, occurred_at: Time.current.change(sec: 0))
    # スタッフからの報告から上げるとき: 本文だけを入れる(名前は入れない)。起きた日時は、届いた日時にしておく
    if (staff_report = StaffReport.find_by(id: params[:staff_report_id]))
      @report.staff_report = staff_report
      @report.body = staff_report.body
      @report.occurred_at = staff_report.created_at.change(sec: 0)
    end
    load_posts
  end

  def create
    @site = posted_site
    unless @site
      return redirect_to new_trouble_report_path, alert: "この現場には書けません。現場を選び直してから、もう一度書いてください。"
    end

    @report = TroubleReport.new(report_params.except(:post_id, :site_id, :staff_report_id))
    @report.site = @site
    Current.set(site: @site) do
      @post_id = report_params[:post_id].presence && Post.find_by(id: report_params[:post_id])&.id
      @report.location_post_name = Post.find_by(id: @post_id)&.name if @post_id
      @report.staff_report = StaffReport.find_by(id: report_params[:staff_report_id]) if report_params[:staff_report_id].present?
    end
    @report.location_text = report_params[:location_text].to_s
    @report.photo_uploads = params.dig(:trouble_report, :photos)
    @report.write_author(Current.user)
    if @report.save
      redirect_to trouble_report_path(@report), notice: "トラブル報告を送りました。会社と現場の画面に出ています。"
    else
      load_posts
      render :new, status: :unprocessable_entity
    end
  end

  def show
    @comment = @report.comments.new
    @report.comments.reset
  end

  # 「確認しました」の印を付ける・外す(checked=1 で付ける。それ以外は外す)
  def update
    if params[:checked] == "1"
      @report.check!(Current.user)
      notice = "確認しましたの印を付けました。現場の画面にも出ます。"
    else
      @report.uncheck!
      notice = "確認しましたの印を外しました。"
    end
    redirect_to trouble_report_path(@report), notice:
  end

  def destroy
    @report.destroy!
    redirect_to trouble_reports_path, notice: "トラブル報告を1件削除しました。"
  end

  private

  def set_report
    @report = find_trouble_report(params[:id])
  rescue ActiveRecord::RecordNotFound
    raise unless action_name == "show"

    # 開いていた報告が削除されたとき(ほかの人の削除で画面が新しくなったときも)。見る権限が無いときも同じ画面
    render :gone, status: :not_found
  end

  def require_admin_for_report
    return if Current.user.admin?

    redirect_to trouble_report_path(@report), alert: "確認の印と削除は、会社の管理者だけが使えます。"
  end

  def report_params
    params.require(:trouble_report).permit(:category, :occurred_at, :body, :post_id, :location_text, :site_id, :staff_report_id)
  end

  # 書く画面を開いたときの現場(隠し欄)。その人が使える現場でなければ nil。
  # 隠し欄が無い送信(古い画面など)は、今の現場にする
  def posted_site
    site_id = report_params[:site_id]
    return Current.site if site_id.blank?

    Current.user.accessible_sites.find_by(id: site_id)
  end

  # 場所の配置場所は、書く現場のものから選ぶ
  def load_posts
    @posts = Current.set(site: @site) { Post.order(:id).to_a }
  end
end
