# ★ 追加: 編集する日付(配置・出勤・時間割の対象日)の切り替え。
# 選んだ日付はログイン中の利用者のセッションにだけ保存し、
# 割り当てや時間割のデータ自体は日付ごとにDBへ保存される。
class WorkDatesController < ApplicationController
  def update
    date = case params[:shift]
    when "prev"  then Current.work_date - 1
    when "next"  then Current.work_date + 1
    when "today" then Date.current
    else
      begin
        Date.iso8601(params[:date].to_s)
      rescue ArgumentError # Date::Error も、長すぎる文字列の ArgumentError もまとめて受ける
        nil
      end
    end

    if date
      # 選んだ日付を使う(夜勤の最中に自動で前の日にしていた分は取り消す。ApplicationController の先頭)
      clear_night_shift_date!
      session[:work_date] = date.iso8601
      session[:work_date_chosen_on] = Date.current.iso8601 # 選んだ日のうちだけ使う(ApplicationController#set_work_date)
      redirect_back fallback_location: rotation_path
    else
      redirect_back fallback_location: rotation_path, alert: "日付の指定が正しくありません。"
    end
  end
end
