# その日の時間割(今の現場)を「どのコマに誰がいたか」の形で控え、操作の前後を比べる。
# 変更の記録(ScheduleChangeLog)の説明文を作るのに使う。
#
#   コマの見分け方 = 時刻(始まり〜終わり) + 場所(持ち場は配置場所名、休憩・待機は班名つき)
#   例: 10:00〜10:30 正面ゲート に 鈴木 → 田中 なら「10:00〜10:30 正面ゲート: 鈴木 → 田中」
class ScheduleSnapshot
  # { [始まり, 終わり, 場所] => [名前, ...] }
  def self.capture(date)
    ScheduleSlot.where(work_date: date).includes(:staff, :post, :rotation_group).each_with_object({}) do |slot, map|
      start_time = slot.start_time.strftime("%H:%M")
      end_time = slot.end_time.strftime("%H:%M")
      (map[[ start_time, end_time, place_label(slot) ]] ||= []) << slot.staff&.name.to_s
    end.transform_values(&:sort)
  end

  def self.place_label(slot)
    case slot.slot_type
    when "rest" then "休憩（#{slot.rotation_group&.name}）"
    when "standby" then "待機（#{slot.rotation_group&.name}）"
    else slot.display_name.presence || "（配置場所なし）"
    end
  end

  # 前後で顔ぶれが変わったコマを、時刻の順に人が読める1行ずつにする
  def self.diff(before, after)
    (before.keys | after.keys).sort.filter_map do |key|
      removed = subtract(before.fetch(key, []), after.fetch(key, []))
      added = subtract(after.fetch(key, []), before.fetch(key, []))
      next if removed.empty? && added.empty?

      start_time, end_time, place = key
      head = "#{start_time}〜#{end_time} #{place}"
      if removed.any? && added.any? then "#{head}: #{removed.join('・')} → #{added.join('・')}"
      elsif added.any? then "#{head}: #{added.join('・')} が入る"
      else "#{head}: #{removed.join('・')} が外れる"
      end
    end
  end

  # 同じ名前の人が2人いても数で比べる(配列の引き算だと両方消えてしまう)
  def self.subtract(names, others)
    rest = others.dup
    names.reject { |name| (i = rest.index(name)) && rest.delete_at(i) }
  end
  private_class_method :subtract
end
