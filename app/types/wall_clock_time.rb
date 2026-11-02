# 時刻だけの列(コマの開始・終了など)の型。「08:00」を時差の変換なしにそのまま保存・比較する。
#
# アプリは日本時間で動くので、Time.zone.local(...) で作った 08:00 をそのまま入れると、
# 標準の型は UTC に直して 23:00 と保存してしまう。ここで時・分・秒だけを取り出し、
# DB から読んだ値と同じ形(2000-01-01 の UTC)にそろえる
class WallClockTime < ActiveRecord::Type::Time
  private

  def cast_value(value)
    value = super
    return value unless value.respond_to?(:hour)

    ::Time.utc(2000, 1, 1, value.hour, value.min, value.sec)
  end
end
