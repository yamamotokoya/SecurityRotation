# 試用のあとにプランを選ぶ画面(決まりは Organization の先頭)。会社の管理者だけ。
# 試用が終わって最初に画面を開いたとき、ApplicationController#show_plan_choice_once がここへ1回だけ移す。
# 選ぶと会社に残し(/numbers で数える)、会社に頼む → 会社に渡す1枚(/for-company)、法人 → 法人の申し込み、
# 個人 → 支払いの画面、無料 → 元の画面へ。「会社に頼む」も法人(corporate)を選んだ扱いにする(帯の「プランを選ぶ」を消す)。
# 選ばなければ無料プランのまま(何も変えない)
class PlanChoicesController < ApplicationController
  before_action :require_admin
  before_action :set_organization

  def show
    return redirect_to rotation_path unless @organization.plan_choice_open?

    # 先読み(prefetch)では「出した」にしない(本人が見ていないため)
    if @organization.plan_choice_shown_at.nil? && !DailyPageVisit.prefetch?(request)
      @organization.update!(plan_choice_shown_at: Time.current)
    end
    @max_attendance = @organization.trial_max_attendance
  end

  def create
    choice = params[:choice].to_s
    return redirect_to plan_choice_path, status: :see_other unless Organization::PLAN_CHOICES.include?(choice)

    if @organization.plan_choice_open?
      @organization.update!(plan_choice: choice, plan_chosen_at: Time.current,
                            plan_choice_shown_at: @organization.plan_choice_shown_at || Time.current)
    end

    case choice
    when "corporate"
      redirect_to (params[:to] == "for_company" ? for_company_path : apply_path(type: "corporate")), status: :see_other
    when "personal"
      redirect_to billing_path, status: :see_other,
        notice: "「お支払いを登録する」からカードを登録すると、個人プラン（1日の出勤#{Organization::PERSONAL_ATTENDANCE_LIMIT}人まで）になります。"
    else
      redirect_to rotation_path, status: :see_other,
        notice: "無料プラン（1日の出勤#{Organization::FREE_ATTENDANCE_LIMIT}人まで）で続けます。プランはあとからお支払いの画面で変えられます。"
    end
  end

  private

  def set_organization
    @organization = Current.user.organization
  end

  def allowed_without_site? = true
end
