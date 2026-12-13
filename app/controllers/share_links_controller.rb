# ★ 追加: 編集中の日付の時間割を、隊員がログイン不要で見られる閲覧専用
# リンクとして発行・再発行する(再発行すると古いリンクは無効になる)。
# 共有リンクは日の行に持つ(勤務を分けた現場でも1日1つ。勤務ごとの見出しで表を分ける。WorkDay の先頭)
class ShareLinksController < ApplicationController
  def create
    work_day = WorkDay.day_row(Current.work_date)
    reissued = work_day.share_token.present?
    work_day.issue_share_token!

    notice = reissued ? "共有リンクを再発行しました。以前のリンクは見られなくなります。" : "共有リンクを発行しました。"
    redirect_to board_rotation_groups_path, notice: notice
  end
end
