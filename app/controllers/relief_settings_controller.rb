# 休憩回しの登録(設定▾の中。ROADMAP 2-16)。休憩回しは現場全体のきまりなので、ローテーションの画面から分けた。
# 決めるのは休憩回しの範囲(Site#shared_relief)だけ: すべての配置場所に入る(標準)/ローテーションごと・配置場所ごとに付ける。
# 選ぶとすぐ保存し、次に時間割を作るときから使う(作った時間割は変えない)。計算の決まりは SharedReliefScheduler の先頭。
# 配置場所ごとに「どのローテーションの休憩回しが入るか」を選ぶ欄は、わかりにくいので 2026-11-26 に外した
class ReliefSettingsController < ApplicationController
  def show
  end

  # 休憩回しの範囲(現場ごと)。すべての配置場所に入るか(標準)、ローテーションごと・配置場所ごとに付けるか
  def update
    shared = params[:shared_relief] == "1"
    Current.site.update!(shared_relief: shared)
    mode = shared ? "すべての配置場所に入る" : "ローテーションごと・配置場所ごとに付ける"
    redirect_to relief_setting_path, notice: "休憩回しの範囲を「#{mode}」にしました。次に時間割を作るときから使います。"
  end
end
