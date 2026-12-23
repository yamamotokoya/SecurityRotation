# 時間割の画面(全部の班)の「人ごと」の表。縦 = 時刻、横 = その日のスタッフ全員。
#
# ■ 時刻の行
# その日の全部の班のコマの境目(始まり・終わり)を集めて並べ、隣り合う境目の間を1行にする。
# 時刻は勤務日の0時からの分(夜勤の翌02:00 は 26 * 60。決まりは ShiftClock の先頭)で比べるので、
# 夜勤の班や交代の間隔が違う班が混ざっても行がずれない。
#
# ■ 列の並び
# 班の並び(配置の画面と同じ。RotationDisplayOrder)→ 班の中は場所ごとの表と同じ並び
# (名前順)。
# ほかの班へ休憩回しで入る人は、1回だけ出す。出すのは、その人のコマがいちばん多い班の列(同じなら先に出てくる班)。
# 持ち場の人がほかの班の配置場所へ1コマだけ回っても、自分の班の見出しの下に並ぶ(作り手の声 2026-12-01。
# 弁天門の人が池之端門の見出しの下に並び、マスがすべて「弁天門へ」になっていた)。
# 全体の休憩回しの人(班をまたいで全部の班を回る人。どの班にも属さない)は、班の列に入れず、
# 右端に「全体の休憩回し」のまとまりとして並べる(OVERALL_RELIEF)。
#
# ■ セル
# 左の時刻の列の1行ごとに1マス(rowspan でつなげない)。続けて同じ配置場所・同じ休憩・同じ待機のコマは
# 「続き」(run)としてまとめて見て、行ごとに同じ名前をくり返して出す。長さ(「60分」)は続きの最初の行だけ。
# 現場の声: つながったマスより、1コマずつのほうが今のコマ・自分の行を追いやすい。
# - 同じ人が同じ時間に2つの班に入っている(手動の入れ替えなどで重なった)ときは、黙って1つだけ出さず、
#   「重なり」として両方の持ち場を出し、表の上の知らせにも出す(overlaps)
# - その日の表に無いコマ(前の日の夜勤の続き・次の日の早い時間)は、場所ごとの表と同じく
#   空きに見えないよう「前の日」「次の日」を添えて薄く出す(:elsewhere)
# - その人のその日の最初のコマより前・最後のコマより後の空いたマスは、「開始前」「終了後」と薄く出す
#   (ローテーションの勤務の時間の外・遅れて来る人の来る前。本当に何も入っていない空きと見分けられるように。Board#outside)
module PersonBoardHelper
  Column = Struct.new(:staff, :group, :reliever, keyword_init: true)
  # 続き(run): 同じ配置場所・同じ休憩などが続く間。row は最初の行、rows は行の数
  Run = Struct.new(:kind, :row, :rows, :start_minute, :end_minute, :slot, :label, :slots, keyword_init: true) do
    def minutes = end_minute - start_minute
  end
  # マス: 1行に1つ。中身は続き(run)と同じで、時刻はその行の分。
  # own_slot は、その行の時間を受け持つその人のコマ(続きの中でも行ごとに違うことがある)。
  # 人ごとの表の［編集する］で、押したマスのコマだけを変える・入れ替えるのに使う(休憩・待機・持ち場のマスだけ)
  Cell = Struct.new(:run, :row, :start_minute, :end_minute, :own_slot, keyword_init: true) do
    delegate :kind, :slot, :label, :slots, to: :run
    def empty? = kind == :none
    # 続きの最初の行か
    def first? = row == run.row
    # このマス(その行)の長さ。休憩・待機が続いても、まとめた長さではなくマスごとの長さを出す
    # (1マス目に「60分」と出すと、そのマスが60分に見えるため。2026-12-01 作り手の声)
    def minutes = end_minute - start_minute
  end
  # 重なり: 誰が・いつ(勤務日の0時からの分)・どのコマ
  Overlap = Struct.new(:staff, :start_minute, :end_minute, :slots, keyword_init: true)
  # spans: 人ごとの、その日のコマの最初の始まりと最後の終わり({ スタッフID => [分, 分] })
  Board = Struct.new(:rows, :columns, :cells, :group_spans, :overlaps, :spans, keyword_init: true) do
    def cell_at(staff_id, row) = cells.dig(staff_id, row)

    # 空いたマス(:none)が、その人の勤務の前か後か(:before / :after)。勤務の途中の空きは nil(本当に何も入っていない)
    def outside(staff_id, cell)
      first, last = spans[staff_id]
      return nil unless first

      if cell.end_minute <= first then :before
      elsif cell.start_minute >= last then :after
      end
    end
  end

  def person_board(boards, date)
    slots = boards.flat_map { |board| board[:schedule_slots] }
    return nil if slots.empty?

    bounds = slots.flat_map { |slot| [ slot.start_minute, slot.end_minute ] }.uniq.sort
    rows = bounds.each_cons(2).to_a
    columns = person_board_columns(boards, date)
    slots_by_staff = slots.group_by(&:staff_id)
    # 前の日・次の日のコマ(夜勤は翌朝まで続く)。この日の表の時間と重なる分だけ、空いたセルに薄く出す
    other_day_slots = ScheduleSlot.where(work_date: (date - 1)..(date + 1), staff_id: columns.map { |c| c.staff.id })
                                  .where.not(work_date: date).includes(:post, :rotation_group).group_by(&:staff_id)
    runs = columns.to_h do |column|
      [ column.staff.id, person_board_runs(rows, date, slots_by_staff.fetch(column.staff.id, []), other_day_slots.fetch(column.staff.id, [])) ]
    end
    cells = runs.to_h do |staff_id, list|
      staff_slots = slots_by_staff.fetch(staff_id, [])
      [ staff_id, list.flat_map do |run|
        (run.row...(run.row + run.rows)).map do |row|
          from, to = rows[row]
          own_slot = staff_slots.find { |s| s.start_minute <= from && s.end_minute >= to } if %i[duty rest standby].include?(run.kind)
          Cell.new(run:, row:, start_minute: from, end_minute: to, own_slot:)
        end
      end ]
    end
    group_spans = columns.chunk_while { |a, b| a.group == b.group }.map { |chunk| [ chunk.first.group, chunk.size ] }
    overlaps = columns.flat_map do |column|
      runs[column.staff.id].select { |run| run.kind == :overlap }
                           .map { |run| Overlap.new(staff: column.staff, start_minute: run.start_minute, end_minute: run.end_minute, slots: run.slots) }
    end

    spans = slots_by_staff.transform_values { |list| [ list.map(&:start_minute).min, list.map(&:end_minute).max ] }

    Board.new(rows:, columns:, cells:, group_spans:, overlaps:, spans:)
  end

  # 重なりのセル・知らせに出す持ち場(「正面ゲート（東園）」)
  def person_board_place(slot) = "#{slot.display_name.presence || "（名前なし）"}（#{slot.rotation_group.name}）"

  # 前の日・次の日のコマに添える言葉
  def person_board_other_day(slot, date) = { -1 => "前の日", 1 => "次の日" }[(slot.work_date - date).to_i]

  # 行の時刻の札(「08:00」「翌02:00」)
  def person_board_time(minute) = ShiftClock.label(minute)

  # 今のコマに色を付ける仕組み(now_slot_controller.js)に渡す、勤務日の0時の時刻(ミリ秒)。
  # 今日の時間割と、夜勤が今も続いているかもしれない前の日の時間割のときだけ返す(ほかの日は色を付けない)
  def now_day_start(date)
    return nil unless now_slot_date?(date)

    ShiftClock.at(date, 0).to_i * 1000
  end

  # 今の時刻を、その勤務日の0時からの分で(夜勤の翌02:00 は 1560)。今日・前の日の時間割のときだけ。
  # 画面を作るときに今のコマ(行)へ is-now を付けるのに使う(JS が動く前から色が付いているように)
  def now_minute(date)
    return nil unless now_slot_date?(date)

    (Time.current - ShiftClock.at(date, 0)) / 60
  end

  # その行(勤務日の0時からの分で from〜to)が今のコマか
  def now_slot?(now, from, to) = now.present? && from <= now && now < to

  # 共有リンク(スタッフ向け)の行・1日の流れの項目に付ける、今のコマの印。
  # range は実際の日時の範囲(ScheduleSlot#real_range など)。日付で絞らなくても、今を含むコマにしか付かない
  # (夜勤の翌朝のコマも、過去・未来の日のコマもそのまま正しく分かる)
  def now_range?(range) = range.present? && range.cover?(Time.current)

  def now_range_class(range) = now_range?(range) ? " is-now" : ""

  # ページの中の小さな JS が1分ごとに次のコマへ移すための時刻(ミリ秒)と、今のコマなら aria-current
  def now_range_attributes(range)
    return "" if range.blank?

    tag.attributes(data: { now_from: (range.begin.to_r * 1000).to_i, now_to: (range.end.to_r * 1000).to_i },
                   aria: { current: ("time" if now_range?(range)) })
  end

  # 全体の休憩回しの人の列の名前を押したときに使うローテーション(その人のコマがいちばん多いローテーション)。
  # 2人の1日の入れ替え(StaffDaySwap)は、2人が入っているローテーションを全部入れ替えるので、どれを渡してもよい
  def person_board_home_group(staff, boards)
    counts = boards.to_h { |board| [ board[:rotation_group], board[:schedule_slots].count { |slot| slot.staff_id == staff.id } ] }
    group, count = counts.max_by(&:last)
    group if count.to_i.positive?
  end

  private

  def now_slot_date?(date) = date.present? && date.between?(Date.current - 1, Date.current)

  # 全体の休憩回し(班をまたいで全部の班を回る人)の列のまとまり。どの班にも属さないので、班の列とは別に右端へ並べる
  OVERALL_RELIEF = Struct.new(:id, :name).new(nil, "全体の休憩回し").freeze

  def person_board_columns(boards, date)
    seen = Set.new
    site_id = boards.first&.dig(:rotation_group)&.site_id
    overall_ids = site_id ? shared_reliever_ids_on(site_id, date, boards.map { |board| board[:rotation_group].id }) : Set.new
    # 人ごとに、コマがいちばん多い班(同じなら先に出てくる班)
    home = {}
    boards.each_with_index do |board, i|
      board[:schedule_slots].group_by(&:staff_id).each do |staff_id, list|
        home[staff_id] = [ -list.size, i ] if !home[staff_id] || ([ -list.size, i ] <=> home[staff_id]).negative?
      end
    end
    columns = boards.each_with_index.flat_map do |board, i|
      group = board[:rotation_group]
      staffs = board[:schedule_slots].map(&:staff).compact.uniq.sort_by { |staff| staff.name.to_s }
      staffs.filter_map do |staff|
        next if overall_ids.include?(staff.id)
        next unless home[staff.id].last == i && seen.add?(staff.id)

        Column.new(staff:, group:, reliever: false)
      end
    end
    overall = boards.flat_map { |board| board[:schedule_slots].map(&:staff) }.compact.uniq
                    .select { |staff| overall_ids.include?(staff.id) }.sort_by { |staff| staff.name.to_s }
    columns + overall.map { |staff| Column.new(staff:, group: OVERALL_RELIEF, reliever: true) }
  end

  def person_board_runs(rows, date, staff_slots, other_day_slots)
    runs = []
    rows.each_with_index do |(from, to), row|
      covering = staff_slots.select { |s| s.start_minute <= from && s.end_minute >= to }
      slot = covering.first
      kind = covering.size > 1 ? :overlap : person_board_kind(slot)
      if kind == :none
        row_range = ShiftClock.at(date, from)...ShiftClock.at(date, to)
        slot = other_day_slots.find { |s| ScheduleSlot.ranges_overlap?(s.real_range, row_range) }
        kind = :elsewhere if slot
      end
      last = runs.last
      if last && person_board_same?(last, kind, slot, covering)
        last.rows += 1
        last.end_minute = to
      else
        runs << Run.new(kind:, row:, rows: 1, start_minute: from, end_minute: to, slot:, slots: covering,
                        label: slot&.display_name.presence)
      end
    end
    runs
  end

  def person_board_kind(slot)
    return :none unless slot
    return :rest if slot.rest?
    return :standby if slot.standby?

    :duty
  end

  def person_board_same?(run, kind, slot, covering)
    return false unless run.kind == kind

    case kind
    when :duty
      run.slot.post_id == slot.post_id && run.label == slot.display_name.presence &&
        run.slot.rotation_group_id == slot.rotation_group_id
    when :overlap
      run.slots.map { |s| [ s.rotation_group_id, s.post_id, s.slot_type ] }.sort == covering.map { |s| [ s.rotation_group_id, s.post_id, s.slot_type ] }.sort
    when :elsewhere
      run.slot.id == slot.id
    else
      true
    end
  end
end
