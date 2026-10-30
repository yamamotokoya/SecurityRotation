# ★ 追加: 編集中の日付の時間割を、隊員がログイン不要で見られる閲覧専用
# リンクとして発行・再発行する(再発行すると古いリンクは無効になる)。
class ShareLinksController < ApplicationController
  def create
    work_day = Current.work_day
    reissued = work_day.share_token.present?
    work_day.issue_share_token!

    notice = reissued ? "共有リンクを再発行しました。以前のリンクは見られなくなります。" : "共有リンクを発行しました。"
    redirect_to board_rotation_groups_path, notice: notice
  end
end
