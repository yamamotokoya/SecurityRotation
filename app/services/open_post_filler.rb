# どのローテーションにも組み込まない、必要な時間のある配置場所(Post#open_on?。Post の先頭の「必要な時間」の (B))に、
# その時間に休憩になっている人を入れる(作り手の決め 2026-12-01)。
# その日に休憩中の人を出せる配置場所(ローテーション・一日中の交代ありの配置)が無い日は、ここでは扱わず、その配置場所の人で
# 交代する(Post.relief_source_on?。作り手の決め 2026-12-11)。
# 必要な時間が1コマ以内の配置場所(Post#short_on?。短い配置)は、交代なしの配置も、休憩の人を出す配置場所(1コマより長い交代ありの
# 配置を含む)があればここで扱う(Post の先頭の「必要な時間」の (D)。作り手の決め 2026-12-11 の2回目)。
#
# - その配置場所専用の人は取らない(自動配置〈StaffAllocator〉で人を入れず、ローテーションの人数にも数えない)
# - ローテーションごとの時間割を作ったあとに、必要な時間の中を時刻の順に見て、その時刻に休憩のコマにいる人
#   (その時刻に勤務時間内のローテーションの人)を入れる。その人の休憩のコマ1つが、そのままこの配置場所のコマになる
#   (コマの長さは、その人のローテーションのコマのまま。15分だけの必要な時間でも、重なる30分のコマに入る)
# - 選ぶのは、その日それまでの休憩が多い人から(休憩の偏りを減らす)。同じなら1日の休憩が多い人、登録の順
#   (配置場所の名前やローテーションの近さでは選ばない)
# - 重要な配置場所には D(要注意人物)の人を入れない。資格の要る配置場所には、資格者が要る分は資格者だけを入れる。
#   入れられる人がいなければ空けたまま知らせる(資格の無い人・D の人で埋めない)。NGペアは同じ配置場所に入れない
# - 1日の休憩が0になる人を出さない(その人の最後の1コマの休憩は取らない)
# - すでにその配置場所に入っている人(マスの変更でここへ回した人・作り直していない班の人が入っているコマ)は、その人数ぶん
#   埋まっているものとして数える(二重に入れない)。マスの変更でここから抜けた時刻(vacated_post_id)は、空けたままにする
#   (ScheduleOverride の先頭の決まりと同じ)
# - 交代なしの配置の人の休憩(休憩の時間)・マスの変更で決めた休憩は取らない。同じ人を同じ時間に二重に入れない
#   (休憩のコマを配置場所のコマに変えるだけ)
# - 誰も入れない時間は空けておく(時間割の画面の知らせ・配置の画面のカードで分かる。gaps)
# - 同じ人が通しで入る決まりは作らない(交代で入ってよい)
#
# コマは、その配置場所の RotationGroup(交代ありの配置の専用のもの)に書く(休憩回しを共有する日の休憩回しの人と同じ)。
# この班の表ではマスを変えられない(ScheduleSlotsController。元のローテーションの表で変える)。
# ローテーションの時間割を作り直すたびに入れ直す(refill!)。入れ直すのは、作り直した班の人にかかわる分だけ(staff_ids)。
# その人たちが入っていたコマを、その人のローテーションの休憩のコマに戻してから選び直す(来た時刻から後だけ組み直すときは、
# その時刻から後だけ)。ほかの班の人がすでに入っているコマはそのまま。空いた分は、作り直した班の人を先に選び、
# いなければほかの班の休憩中の人を入れる。一括で作るとき(call_grouped_by_code)は全部を選び直す。
# 休憩回しが現場全体の日(Site#shared_relief)で、休憩回しを共有するまとまりに入った配置場所は、SharedReliefScheduler が
# この形で回すので、ここでは扱わない。
class OpenPostFiller
  SHIFTS = [ -ShiftClock::DAY_MINUTES, 0, ShiftClock::DAY_MINUTES ].freeze

  # その日の、ここで扱う配置場所と RotationGroup({ 配置場所 => 班 })
  def self.targets(date)
    posts = Post.active_on(date).includes(:post_activations).order(:id).to_a
    sources = Post.open_sources(date, posts)
    posts.select { |post| post.open_on?(date, sources:) }.filter_map do |post|
      group = RotationGroup.for_post!(post, solo: post.solo_on?(date))
      [ post, group ] unless SharedReliefScheduler.shared_on?(group, date)
    end.to_h
  end

  # 入れ直す(ローテーションの時間割を作ったあと・作り直したあとに呼ぶ)。扱う配置場所が無ければ何もしない。
  # staff_ids: 作り直した班の人(nil なら全部を選び直す)
  def self.refill!(date, from_minute: nil, staff_ids: nil)
    targets = targets(date)
    return true if targets.empty?

    new(targets, date:, from_minute:, staff_ids:).call
  end

  # 埋まっているものとして数える時間(マスの変更でその配置場所から抜けた時刻。ScheduleOverride#vacated_post_id)
  Span = Struct.new(:start_minute, :end_minute, :staff_id)
  def self.vacated_spans(date, post_ids, slots)
    ScheduleOverride.where(work_date: date, vacated_post_id: post_ids).to_a.group_by(&:vacated_post_id).transform_values do |changes|
      changes.filter_map do |change|
        slot = slots.find { |s| s.staff_id == change.staff_id && s.start_minute == change.start_minute }
        Span.new(change.start_minute, slot.end_minute, nil) if slot
      end
    end
  end

  # 空いている時間 [[配置場所, 始まり, 終わり], ...](勤務日の0時からの分)。時間割の画面・配置の画面の知らせに使う。
  # 時間割がまだ無い日は空
  def self.gaps(date, posts: nil)
    posts ||= Post.active_on(date).includes(:post_activations).to_a.then do |all|
      sources = Post.open_sources(date, all)
      all.select { |post| post.open_on?(date, sources:) }
    end
    return [] if posts.empty?

    slots = ScheduleSlot.where(work_date: date).to_a
    return [] if slots.empty?

    day_from, day_to = slots.map(&:start_minute).min, slots.map(&:end_minute).max
    vacated = vacated_spans(date, posts.map(&:id), slots)
    posts.flat_map do |post|
      covered = slots.select { |slot| slot.duty? && slot.post_id == post.id } + vacated.fetch(post.id, [])
      # 夜勤の日は日をまたいだ同じ時刻で比べる。その日の時間割の時間と重ならない(だれも勤務していない時間の)
      # 必要な時間も、空いている時間として出す
      windows = SHIFTS.map { |shift| [ post.need_start_minute + shift, post.need_end_minute + shift ] }
      windows = windows.select { |from, to| from < day_to && to > day_from }.presence || [ windows[1] ]
      windows.flat_map do |from, to|
        missing_ranges(from, to, covered, post.required_count.to_i).map { |a, b| [ post, a, b ] }
      end
    end
  end

  # from〜to のうち、人数(need)に足りない時間
  def self.missing_ranges(from, to, slots, need)
    bounds = ([ from, to ] + slots.flat_map { |slot| [ slot.start_minute, slot.end_minute ] }).select { |m| m.between?(from, to) }.uniq.sort
    ranges = bounds.each_cons(2).select { |a, b| slots.count { |slot| slot.start_minute <= a && slot.end_minute >= b } < need }
    ranges.each_with_object([]) do |(a, b), merged|
      merged.last && merged.last[1] == a ? merged.last[1] = b : merged << [ a, b ]
    end
  end

  # targets: { 配置場所 => RotationGroup }
  def initialize(targets, date: Current.work_date, from_minute: nil, staff_ids: nil)
    @targets = targets
    @date = date
    @from_minute = from_minute
    @staff_ids = staff_ids&.to_set
  end

  def call
    ScheduleSlot.transaction do
      undo_previous!
      load_slots
      @targets.sort_by { |post, _| [ post.need_start_minute, post.id ] }.each { |post, group| fill_post(post, group) }
      write!
    end
    true
  end

  private

  def open_group_ids = @targets.values.map(&:id)

  # 選び直すコマ(作り直した班の人が入っていたコマ。来た時刻から後だけ組み直すときは、その時刻から後だけ)
  def redo?(slot) = (@staff_ids.nil? || @staff_ids.include?(slot.staff_id)) && (@from_minute.nil? || slot.start_minute >= @from_minute)

  # 前に入れたコマを、その人のローテーションの休憩のコマに戻す(その人のローテーションに、もうその時間のコマがあれば消すだけ)
  def undo_previous!
    previous = ScheduleSlot.where(work_date: @date, rotation_group_id: open_group_ids).to_a.select { |slot| redo?(slot) }
    return if previous.empty?

    others = ScheduleSlot.where(work_date: @date, staff_id: previous.map(&:staff_id).uniq).where.not(rotation_group_id: open_group_ids).to_a.group_by(&:staff_id)
    rows = previous.filter_map do |slot|
      own = others.fetch(slot.staff_id, [])
      next if own.any? { |other| other.start_minute < slot.end_minute && slot.start_minute < other.end_minute }

      home_id = own.map(&:rotation_group_id).tally.max_by(&:last)&.first ||
        RotationGroupStaff.where(work_date: @date, staff_id: slot.staff_id).where.not(rotation_group_id: open_group_ids).pick(:rotation_group_id)
      next unless home_id

      { rotation_group_id: home_id, work_date: @date, staff_id: slot.staff_id, post: nil, start_time: slot.start_time,
        end_time: slot.end_time, next_day: slot.next_day, slot_type: :rest }
    end
    ScheduleSlot.where(id: previous.map(&:id)).delete_all
    ScheduleSlot.insert_built!(rows)
  end

  # その日のコマ(交代なしの配置の班と、ここで扱う班は除く)。休憩のコマが、入れられる候補。
  # すでにその配置場所に入っている人(マスの変更で回した人・選び直さずに残したコマ)と、マスの変更で抜けた時刻は、埋まっている分
  def load_slots
    fixed_ids = RotationGroup.where(rotation_type: :fixed).ids
    @slots = ScheduleSlot.where(work_date: @date).where.not(rotation_group_id: open_group_ids + fixed_ids).includes(:staff).to_a
    kept_open = ScheduleSlot.where(work_date: @date, rotation_group_id: open_group_ids).includes(:staff).to_a
    post_ids = @targets.keys.map(&:id)
    vacated = self.class.vacated_spans(@date, post_ids, @slots + kept_open)
    @occupied = post_ids.to_h do |post_id|
      [ post_id, (@slots + kept_open).select { |slot| slot.duty? && slot.post_id == post_id } + vacated.fetch(post_id, []) ]
    end
    @taken = {} # 休憩のコマ => [配置場所, 班]
    @by_staff = @slots.group_by(&:staff_id)
    staffs = (@slots + kept_open).map(&:staff).compact.uniq
    @changes = ScheduleOverride.by_staff_minute(@date, staffs.map(&:id))
    @requirements = QualificationBook.requirements_by_post(post_ids)
    @qualification_book = QualificationBook.new(staffs)
    @score_book = ScoreBook.new(staffs, @date)
    @ng_pairs = NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set
  end

  def free?(slot)
    slot.rest? && !@taken.key?(slot) && !@changes.key?([ slot.staff_id, slot.start_minute ]) &&
      (@from_minute.nil? || slot.start_minute >= @from_minute) && keeps_a_rest?(slot)
  end

  # この休憩のコマを取っても、その人の1日の休憩が0にならないか(最後の1コマは取らない)
  def keeps_a_rest?(slot)
    @by_staff.fetch(slot.staff_id, []).any? { |other| other != slot && (other.rest? || other.standby?) && !@taken.key?(other) }
  end

  # その時刻にその配置場所に入っている人(埋まっている分)
  def covering(post, t)
    (@occupied[post.id] + @taken.select { |_, (taken_post, _)| taken_post.id == post.id }.keys)
      .select { |slot| slot.start_minute <= t && t < slot.end_minute }
  end

  # 必要な時間の中を時刻の順に見て、必要人数に足りない時刻に、その時刻に休憩のコマにいる人を入れていく
  def fill_post(post, group)
    need = post.required_count.to_i
    SHIFTS.each do |shift|
      t = post.need_start_minute + shift
      finish = post.need_end_minute + shift
      t = [ t, @from_minute ].max if @from_minute
      while t < finish
        present = covering(post, t)
        if present.size >= need
          t = present.map(&:end_minute).min
        elsif (slot = choose(post, t, present, need))
          @taken[slot] = [ post, group ]
        else
          # 入れられる人がいない(空けたまま)。次に休憩のコマが始まる時刻・入っている人が抜ける時刻から見直す
          t = (@slots.select { |s| free?(s) && s.start_minute > t }.map(&:start_minute) + present.map(&:end_minute)).min || finish
        end
      end
    end
  end

  def choose(post, t, present, need)
    candidates = @slots.select { |slot| free?(slot) && slot.start_minute <= t && t < slot.end_minute }
    candidates = candidates.reject { |slot| ng_on_post?(slot, present) }
    # 重要な配置場所には D の人を入れない
    candidates = candidates.reject { |slot| @score_book.caution?(slot.staff) } if post.important?
    # 資格者が要る分は、資格者だけ(残りの席の数が、足りない資格者の数と同じになったら)
    remaining = need - present.size
    @requirements.fetch(post.id, []).each do |req|
      short = req.required_count - present.count { |slot| slot.staff && @qualification_book.qualified?(slot.staff, req.qualification_id) }
      candidates = candidates.select { |slot| @qualification_book.qualified?(slot.staff, req.qualification_id) } if short.positive? && short >= remaining
    end
    candidates.min_by do |slot|
      [ @staff_ids.nil? || @staff_ids.include?(slot.staff_id) ? 0 : 1,
        -rest_minutes(slot.staff_id, before: slot.start_minute), -rest_minutes(slot.staff_id), slot.staff_id ]
    end
  end

  # その人の休憩の分数(before より前に終わる分だけ。入れたコマは数えない)
  def rest_minutes(staff_id, before: nil)
    @by_staff.fetch(staff_id, []).sum do |slot|
      next 0 unless (slot.rest? || slot.standby?) && !@taken.key?(slot)
      next 0 if before && slot.end_minute > before

      slot.duration_minutes
    end
  end

  # 同じ配置場所の同じ時間に、同じ人・NGペアの相手がいるか
  def ng_on_post?(slot, present)
    present.any? { |other| other.staff_id && (other.staff_id == slot.staff_id || @ng_pairs.include?([ slot.staff_id, other.staff_id ])) }
  end

  # 選んだ休憩のコマを、配置場所のコマに変える。ここで扱う班のメンバーは、その配置場所に入った人
  def write!
    @taken.each do |slot, (post, group)|
      slot.update_columns(rotation_group_id: group.id, post_id: post.id, slot_type: ScheduleSlot.slot_types[:duty], updated_at: Time.current)
    end
    members = ScheduleSlot.where(work_date: @date, rotation_group_id: open_group_ids).pluck(:rotation_group_id, :staff_id).group_by(&:first)
    @targets.each_value { |group| group.set_staffs_on!(@date, Array(members[group.id]).map(&:last)) }
  end
end
