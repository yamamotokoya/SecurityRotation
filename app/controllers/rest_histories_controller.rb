# 「休憩が少なめの人」(ROADMAP 2-13 の第1段階。RestHistory の先頭)。
# 時間割の画面のボタンから開く、責任者向けの一覧。直近の出勤で休憩が班の平均より少なめの人を、
# 少ない順に出す。名前を押すと日ごとの数字が開く。知らせるだけで、時間割は変えない。
# スタッフには見せない(ログインした人だけ。共有リンクには出さない)。
# 今の現場(Current.site)の分だけを RestHistory が読む。スタッフの ID は URL で受け取らない。
class RestHistoriesController < ApplicationController
  before_action :require_rest_history

  def show
    @history = RestHistory.new(Current.work_date)
    @entries = @history.below_average
  end

  private

  # 使えるかどうか(ApplicationController#rest_history_available?)。今はどのプランでも使える
  def require_rest_history
    redirect_to board_rotation_groups_path unless rest_history_available?
  end
end
