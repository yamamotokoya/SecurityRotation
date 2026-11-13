# 記録の画面で「その日その時間その場所に誰がいたか」を引くための帳面。
# 書き写した記録(ScheduleRecord)か、まだ書き写していない日は今の時間割から作った
# 同じ形の行(保存しない ScheduleRecord)を渡す。時刻は "HH:MM" の文字で比べる
# (夜勤で日をまたいだ時刻は "翌02:00"。文字のまま比べても時刻の順になる。ShiftClock の先頭)。
class ScheduleRecordBook
  # 同じ時間帯にその場所に入っていた人たち
  Block = Struct.new(:start_time, :end_time, :entries) do
    def time_range = "#{start_time}〜#{end_time}"
  end

  attr_reader :entries

  def initialize(entries)
    @entries = entries.sort_by { |e| [ e.start_time, e.end_time, e.place_label, e.staff_name.to_s ] }
  end

  def empty? = entries.empty?

  # 夜勤で日をまたいだコマがあるか(記録の画面で「翌日」の時間を選べるようにする)
  def next_day? = entries.any?(&:next_day?)

  def post_names = entries.select(&:duty?).filter_map(&:post_name).uniq.sort

  # 配置場所ごとの1日の並び { "正面ゲート" => [Block, ...] }
  def by_post = post_names.index_with { |name| timeline(name) }

  # 休憩・待機を班ごとに { "A班" => [Block(休憩), ...] }
  def off_duty_by_group
    entries.reject(&:duty?).group_by(&:group_name).sort_by { |name, _| name.to_s }.to_h
           .transform_values { |list| blocks(list) }
  end

  # その配置場所の1日の並び(時間帯ごと)
  def timeline(post_name) = blocks(entries.select { |e| e.duty? && e.post_name == post_name })

  # その時刻にその配置場所にいた人の時間帯と、その前後の時間帯
  def around(post_name, time)
    list = timeline(post_name)
    index = list.index { |block| block.entries.first.covers?(time) }
    return nil unless index

    { previous: (list[index - 1] if index.positive?), current: list[index], next: list[index + 1] }
  end

  # その時刻に入っていた人(配置場所・休憩・待機すべて)
  def at(time) = entries.select { |e| e.covers?(time) }

  # その人の1日のうち、指定のコマの1つ前と1つ後
  def person_neighbors(entry)
    list = entries.select { |e| e.same_person?(entry) }
    index = list.index(entry)
    { previous: (list[index - 1] if index&.positive?), next: (list[index + 1] if index) }
  end

  private

  def blocks(list)
    list.group_by { |e| [ e.start_time, e.end_time ] }.map { |(s, t), group| Block.new(s, t, group) }
  end
end
