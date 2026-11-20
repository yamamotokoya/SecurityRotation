# 日をまたいだ休憩のふり返り(ROADMAP 2-13 の第1段階)。
# 班長(責任者)が朝、時間割の画面で「ここ最近、休憩が少なめの人」を見て、
# 「この人には今日フォローを」と気づくために使う。知らせるだけで、時間割の自動生成には使わない。
# スタッフには見せない(責任者だけ)。
#
#   history = RestHistory.new(date)    # 既定は編集中の日(Current.work_date)、今の現場(Current.site)
#   history.entries                     # その日の時間割に出てくる人、全員(名前順)
#   history.for(staff)                  # その人の分(その日の時間割にいなければ nil)
#   history.below_average               # 直近の休憩が見込みより少ない人を、少ない順に
#
# ■ 数え方
# - 対象は、その日・今の現場の時間割に出てくる人。
# - さかのぼるのは、その人の「その日より前」の直近 LOOKBACK 回(5回)の出勤。日数ではなく出勤の回数
#   (毎日来ない人がいるため)。出勤 = この現場の時間割に1コマでも入っていた日。
#   ただし MAX_DAYS 日(180日)より前は見ない(対象の日の180日前〜前日)。半年以上前の休憩は、
#   今日のフォローの材料にならないため。
#   5回に満たない人はある分だけ、初めての人は0回(差も負担度も0)。
# - 1日ごとの休憩は、休憩と待機のコマの合計(RestSummary と同じ)。勤務時間は、その日のその人の
#   コマ(持ち場・休憩・待機)の長さの合計。1人が別の班にも入っている日は、どちらも班をまたいで合計する
#   (RestSummary と同じ)。
# - 勤務時間に合わせて比べる(4時間の人を8時間の人と同じ休憩の分数で比べると、短い人がいつも
#   「少ない」に出てしまうため)。
#   班の割合 = その日その人が入っていた班の時間割に出てくる人(本人を含む)の休憩の合計 ÷ 勤務時間の合計。
#   見込みの休憩 = その人の勤務時間 × 班の割合。
#   割合は1人ずつの割合の平均ではなく、班全体の合計どうしで割る。短い時間だけ入った人(1時間だけの
#   応援など)の割合が、長く入った人と同じ重みで平均を動かさないようにするため。
#   複数の班に入った日(休憩回しの共有など)は、入った班ぜんぶの人をまとめて1つの割合にする。
#   休憩回しを共有する日は、休憩回しの人の休憩がいちばん多く入った班にだけ書かれるので
#   (RestSummary#includes_other_groups?)、班ごとに分けると割合がずれるため。
#   勤務時間の合計が0分なら割合は0(0で割らない)。
# - 差 = 本人の休憩 − 見込みの休憩(分)。マイナスなら見込みより少ない。
#   分は整数(見込みを四捨五入してから引く。日ごとの差を足すと合計になる)。
# - 負担度の高いコマ = 負担度2以上(Post::HEAVY_BURDEN)の配置場所に入ったコマの数。
#   負担度を設定していない配置場所は1(普通)なので数えない。
#
# ■ どこから読むか
# 時間割のコマ(ScheduleSlot)を読む。過去の日のコマも消さずに残っていて、手動の例外配置
# (ScheduleOverride)で変えた分も、時間割を作るときにコマへ入っている(実際の時間割どおり)。
# 記録(ScheduleRecord)は名前・配置場所名を文字で持つだけで、スタッフや配置場所とつながらない
# (同じ名前の人を見分けられず、負担度も引けない)ので使わない。
# そのため、名簿から消したスタッフ・消した配置場所の分は数えられない(コマが一緒に消えるため)。
# 夜勤のコマは始まった日(work_date)の分として数え、日をまたぐコマも長さどおりに数える。
#
# ■ 会社・現場をまたがない
# 今の現場(Current.site)の班のコマだけを読む。同じ会社の別の現場で入った日は、出勤にも数えない。
# 現場が決まっていなければ何も出さない。
class RestHistory
  LOOKBACK = 5
  MAX_DAYS = 180

  # 1日分(分はすべて整数)。work_minutes はその人の勤務時間、expected_rest_minutes は班の割合で見込んだ
  # その人の休憩、group_names はその日に入っていた班の名前
  Day = Struct.new(:work_date, :rest_minutes, :work_minutes, :expected_rest_minutes, :difference_minutes, :heavy_slots,
                   :group_names, keyword_init: true)

  # 1人分。days は古い日から新しい日の順(最大 LOOKBACK 日)
  Entry = Struct.new(:staff, :days, keyword_init: true) do
    # 直近の出勤での、見込みの休憩との差の合計(分。マイナスなら少ない)
    def difference_total = days.sum(&:difference_minutes)

    # 直近の出勤で、負担度の高い配置場所に入ったコマの合計
    def heavy_slots_total = days.sum(&:heavy_slots)

    def attendance_count = days.size
    def first_time? = days.empty?
    def below_average? = difference_total.negative?
  end

  def initialize(date = Current.work_date)
    @date = date
    @entries = Current.site ? build : []
  end

  attr_reader :entries

  def for(staff) = @entries.find { |entry| entry.staff.id == staff.id }

  # 差の合計がマイナスの人を、少ない順(差の小さい順)に。同じ差なら名前順
  def below_average
    @entries.select(&:below_average?).sort_by { |entry| [ entry.difference_total, entry.staff.name.to_s, entry.staff.id ] }
  end

  private

  def build
    group_ids = RotationGroup.where(site_id: Current.site.id).ids
    slots = ScheduleSlot.where(rotation_group_id: group_ids)

    staff_ids = slots.where(work_date: @date).distinct.pluck(:staff_id)
    return [] if staff_ids.empty?

    # 1人ずつ、その日より前(MAX_DAYS 日まで)の直近の出勤日
    recent_dates = slots.where(staff_id: staff_ids, work_date: (@date - MAX_DAYS)...@date).distinct.pluck(:staff_id, :work_date)
                        .group_by(&:first)
                        .transform_values { |pairs| pairs.map(&:last).sort.last(LOOKBACK) }

    # その日々のコマを、平均のために全員分まとめて読む
    past_slots = slots.where(work_date: recent_dates.values.flatten.uniq)
                      .select(:staff_id, :rotation_group_id, :post_id, :work_date, :slot_type, :start_time, :end_time, :next_day)
                      .to_a
    heavy_post_ids = Post.where(id: past_slots.filter_map(&:post_id).uniq).select(:id, :burden)
                         .select(&:heavy_burden?).map(&:id).to_set
    group_names = RotationGroup.where(id: past_slots.map(&:rotation_group_id).uniq).pluck(:id, :name).to_h
    days = past_slots.group_by(&:work_date).transform_values { |day_slots| DayTally.new(day_slots, heavy_post_ids) }

    Staff.where(id: staff_ids).sort_by { |staff| [ staff.name.to_s, staff.id ] }.map do |staff|
      dates = recent_dates.fetch(staff.id, [])
      Entry.new(staff:, days: dates.map { |date| days.fetch(date).day_for(staff.id, date, group_names) })
    end
  end

  # 1日分のコマから、1人ずつの休憩・勤務時間・入った班・負担度の高いコマを数える
  class DayTally
    def initialize(slots, heavy_post_ids)
      @rest = Hash.new(0)
      @work = Hash.new(0)
      @heavy = Hash.new(0)
      @groups_of = Hash.new { |hash, key| hash[key] = Set.new }
      @members_of = Hash.new { |hash, key| hash[key] = Set.new }
      slots.each do |slot|
        # 時間割に出てくる人は全員(休憩0分の人も)数える
        @rest[slot.staff_id] += RestSummary::OFF_DUTY_TYPES.include?(slot.slot_type) ? slot.duration_minutes : 0
        @work[slot.staff_id] += slot.duration_minutes
        @heavy[slot.staff_id] += 1 if slot.duty? && heavy_post_ids.include?(slot.post_id)
        @groups_of[slot.staff_id] << slot.rotation_group_id
        @members_of[slot.rotation_group_id] << slot.staff_id
      end
    end

    def day_for(staff_id, date, group_names)
      group_ids = @groups_of[staff_id]
      members = group_ids.flat_map { |group_id| @members_of[group_id].to_a }.uniq
      group_work = members.sum { |member| @work[member] }
      group_rest = members.sum { |member| @rest[member] }
      # 0で割らない。整数どうしの割り算で切り捨てないよう、分数(Rational)で計算してから四捨五入する
      expected = group_work.zero? ? 0 : (Rational(group_rest, group_work) * @work[staff_id]).round
      Day.new(work_date: date, rest_minutes: @rest[staff_id], work_minutes: @work[staff_id], expected_rest_minutes: expected,
              difference_minutes: @rest[staff_id] - expected, heavy_slots: @heavy[staff_id],
              group_names: group_ids.filter_map { |group_id| group_names[group_id] })
    end
  end
  private_constant :DayTally
end
