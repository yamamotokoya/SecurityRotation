# 勤務日の中の時刻(夜勤で日をまたぐ時間割のための決まり)。
#
# ■ 夜勤の日付は「始まった日」
# 22:00〜翌6:00 の班は、始まった日の時間割・出勤として扱う(コマの work_date も始まった日)。
# 終業が始業以前(同じ時刻を含む)の班は、終業を翌日の時刻とみなす。最長24時間
# (始業 = 終業は24時間の当務。例: 9:00〜翌9:00)。
#
# ■ 時刻だけの列(コマの開始・終了など)は今までどおり「02:00」のまま保存する。
# 時間割を作るときは、班の始業から翌日かどうかを決める(RotationGroup#day_minute。
# 日をまたぐ班の中では、始業より前の時刻は翌日。コマの終わりは始業と同じ時刻も翌日)。
# 作ったコマ・例外配置には、始まりが翌日かどうかを next_day の列に残す。あとから班の開始・終了時刻を
# 変えても、作り直していない日のコマの読み方(記録・書き写しの時刻)が変わらないようにするため。
# コマの終わりは、始まりより前(または同じ)なら翌日にまたぐ(23:30〜翌00:30)。
# 比べる・並べるときは、勤務日の0時からの分(翌2:00 は 26 * 60)を使う。
#
# ■ 画面・記録では、日をまたいだ時刻を「翌02:00」と書く。
# 記録(ScheduleRecord)の時刻の文字も「翌02:00」の形で残す。「翌」は数字より後ろに並ぶので、
# 文字のまま並べても 22:00 → 23:30 → 翌00:00 → 翌02:00 の順になる
module ShiftClock
  DAY_MINUTES = 24 * 60
  NEXT_DAY = "翌".freeze
  TEXT = /\A(#{NEXT_DAY})?(\d{2}):(\d{2})\z/

  module_function

  # その日の0時からの分(時刻・"HH:MM"・"翌HH:MM" のどれでも)
  def minutes(time)
    case time
    when String
      match = TEXT.match(time) or return nil
      (match[1] ? DAY_MINUTES : 0) + match[2].to_i * 60 + match[3].to_i
    else
      time.hour * 60 + time.min
    end
  end

  # 勤務日の0時からの分を「22:00」「翌02:00」の形にする
  def label(day_minute)
    clock = format("%02d:%02d", (day_minute / 60) % 24, day_minute % 60)
    day_minute >= DAY_MINUTES ? "#{NEXT_DAY}#{clock}" : clock
  end

  # 勤務日の0時からの分を、その勤務日の実際の日時にする(翌日の分は翌日の日時)
  def at(date, day_minute) = Time.zone.local(date.year, date.month, date.day) + day_minute.minutes

  # 時間割の刻み(RotationScheduleGenerator#time_slots)の時刻。決まった日(BASE_DATE)の0時から数え、
  # 翌日の分は次の日付の時刻になる
  BASE_DATE = Date.new(2000, 1, 1)
  def slot_time(day_minute) = at(BASE_DATE, day_minute)
  def slot_minute(time) = ((time - at(BASE_DATE, 0)) / 60).round
  def next_day?(slot_time) = slot_minute(slot_time) >= DAY_MINUTES

  # 時刻の列と next_day の列から、勤務日の0時からの分
  def with_next_day(time, next_day) = minutes(time) + (next_day ? DAY_MINUTES : 0)

  # 画面から送られる「02:00」「翌02:00」を [時刻, 翌日か] にする(正しくなければ nil)
  def parse(text)
    match = TEXT.match(text.to_s.strip) or return nil
    hour, min = match[2].to_i, match[3].to_i
    return nil unless hour.between?(0, 23) && min.between?(0, 59)

    [ Time.zone.local(2000, 1, 1, hour, min), match[1].present? ]
  end
end
