# 自動配置画面で、時間割を作る前に班ごとの休憩の見込みを出す。
#
# 休憩の偏りは「班に何人入れるか」の段階で生まれる(班の中では、余っている人が順番に
# 休むので公平)。時間割を作るときと同じ振り分け(RotationScheduleGenerator.build_cluster_data)
# で各班の人数を見積もり、休憩の割合 (人数 − 席) ÷ 人数 を出す。
# 偏りが大きければ、1人を別の班へ移す・待機の人を入れる、のうち差がいちばん縮まる1手を提案する。
class RestForecast
  # 提案するのは、休憩の割合の差がこれ以上縮まるときだけ
  MIN_IMPROVEMENT = 5

  Unit = Struct.new(:label, :people, :seats, :fixed, :shared, keyword_init: true) do
    def rate = people.positive? ? (([ people - seats, 0 ].max * 100.0) / people).round : 0
    def no_relief? = !fixed && rate.zero?
  end

  Suggestion = Struct.new(:staff, :from_label, :to_label, :before, :after, keyword_init: true)

  # 待機の人が、時間割を作るときにどこへ回るか
  #   kind: :fill(席が足りない班を埋める) / :rest(その班の休憩要員) / :shared(班をまたぐ休憩回し)
  Destination = Struct.new(:label, :kind, keyword_init: true)

  # standby: 待機の人を手で班に決めた分({ cluster_id => [スタッフID, ...] })
  def initialize(posts, staffs, assignments, standby: {}, date: Current.work_date)
    @posts = posts.to_a
    @staffs = staffs.to_a
    @assignments = (assignments || {}).transform_keys(&:to_s).transform_values { |ids| Array(ids).map(&:to_i) }
    @date = date
    @score_book = ScoreBook.new(@staffs, date)
    @key_by_post = @posts.to_h { |post| [ post.id, RotationScheduleGenerator.group_key_for(post, date) ] }
    @shared_keys = find_shared_keys
    shared_ids = @shared_keys.map { |key| RotationScheduleGenerator.cluster_id(key) }
    @standby = (standby || {}).reject { |cluster, _| shared_ids.include?(cluster) }.transform_values { |ids| Array(ids).map(&:to_i) }
    @destinations = {}
    @units = units_for(@assignments, @standby, track: true)
  end

  # 待機の人が今入る班の cluster_id({ スタッフID => cluster_id })。班をまたぐ休憩回しの人は含めない
  def standby_cluster_ids
    @destination_keys.filter_map { |staff_id, key| [ staff_id, RotationScheduleGenerator.cluster_id(key) ] unless key == :shared }.to_h
  end

  # その配置場所が入る班の cluster_id(自動配置画面の待機メンバーの欄の行き先に使う)
  def cluster_id_for(post) = RotationScheduleGenerator.cluster_id(@key_by_post[post.id])

  # 待機の人の行き先(割り当て済みの人や、出勤していない人は nil)
  def destination_for(staff) = @destinations[staff.id]

  # その配置場所の班へ、待機から入る人 [[スタッフ, kind], ...]。
  # 班をまたぐ休憩回しの人は特定の班に入らないので、ここには含めない
  def standby_members_for(post)
    key = @key_by_post[post.id]
    @destination_keys.filter_map { |staff_id, k| [ @staffs.find { |s| s.id == staff_id }, @destinations[staff_id].kind ] if k == key }
  end

  def shared? = @shared_keys.any?

  # その配置場所の班が、休憩回しを班をまたいで共有する班か
  def shared_post?(post) = @shared_keys.include?(@key_by_post[post.id])

  # その配置場所が入る班の見込み(共有する班は、共有するまとまり全体の見込み)
  def for_post(post)
    key = @key_by_post[post.id]
    @units[@shared_keys.include?(key) ? :shared : key]
  end

  def suggestion
    return @suggestion if defined?(@suggestion)

    @suggestion = best_move
  end

  private

  # track: true のときは、待機の人の行き先も覚える(提案のために何度も試す計算では覚えない)
  def units_for(assignments, standby, track: false)
    cluster_data, surplus = RotationScheduleGenerator.build_cluster_data(@posts, @staffs, assignments, score_book: @score_book,
                                                                         date: @date, hold_surplus: true, standby:)
    surplus_ids = surplus.map(&:id)
    relievers = RotationScheduleGenerator.distribute_surplus!(cluster_data, surplus, shared_keys: @shared_keys & cluster_data.keys)
    track_destinations(cluster_data, surplus_ids, relievers, assignments) if track

    units = cluster_data.each_with_object({}) do |(key, data), result|
      next if @shared_keys.include?(key)

      result[key] = Unit.new(label: label_for(key, data), people: data[:staffs].size, seats: data[:required_count], fixed: data[:type] == "fixed", shared: false)
    end
    shared_data = cluster_data.values_at(*(@shared_keys & cluster_data.keys))
    if shared_data.any?
      units[:shared] = Unit.new(label: "休憩回しを共有する班", people: shared_data.sum { |d| d[:staffs].size } + relievers.size,
                                seats: shared_data.sum { |d| d[:required_count] }, fixed: false, shared: true)
    end
    units
  end

  # 班に入る待機の人のうち、席の不足を埋める人を :fill、残りを :rest(休憩要員)とする
  def track_destinations(cluster_data, _surplus_ids, relievers, assignments)
    assigned_ids = assignments.values.flatten
    @destination_keys = {}
    cluster_data.each do |key, data|
      from_standby = data[:staffs].reject { |staff| assigned_ids.include?(staff.id) }
      missing = [ data[:required_count] - (data[:staffs].size - from_standby.size), 0 ].max
      from_standby.each_with_index do |staff, i|
        @destination_keys[staff.id] = key
        @destinations[staff.id] = Destination.new(label: label_for(key, data), kind: i < missing ? :fill : :rest)
      end
    end
    relievers.each do |staff|
      @destination_keys[staff.id] = :shared
      @destinations[staff.id] = Destination.new(label: "休憩回し", kind: :shared)
    end
  end

  def label_for(key, data) = (key.last.to_s.start_with?("SINGLE_POST_") ? data[:posts].first.name : key.last)

  # 時間割を作るときと同じ考え方で、休憩回しを共有する班を決める。
  # まだ RotationGroup が無い班は、既定の時間の班として判定する(保存はしない)
  def find_shared_keys
    groups = @key_by_post.values.uniq.to_h do |key|
      post = @posts.find { |p| @key_by_post[p.id] == key }
      name = key.first == "multi_post" && !key.last.to_s.start_with?("SINGLE_POST_") ? key.last : post.name
      group = RotationGroup.find_by(name:) ||
        RotationGroup.new(name:, rotation_type: key.first, start_time: Time.zone.parse("08:00"), end_time: Time.zone.parse("17:00"), slot_duration_minutes: 30)
      group.rotation_type = post.rotation_type_on(@date) if group.new_record?
      [ key, group ]
    end
    shared = SharedReliefScheduler.shared_groups(groups.values, @date)
    groups.select { |_, group| shared.include?(group) }.keys
  end

  def spread(units)
    rates = units.values.reject(&:fixed).map(&:rate)
    rates.size < 2 ? 0 : rates.max - rates.min
  end

  def extremes(units)
    rates = units.values.reject(&:fixed).map(&:rate)
    [ rates.max, rates.min ]
  end

  def short_of_seats?(units) = units.values.any? { |unit| unit.people < unit.seats }

  # 1人を別の班の配置場所へ移す・待機の人を入れる、のうち差がいちばん縮まる1手
  def best_move
    current = spread(@units)
    return nil if current < MIN_IMPROVEMENT

    first_post_by_key = @posts.group_by { |post| @key_by_post[post.id] }.transform_values(&:first)
    targets = first_post_by_key.reject { |_, post| post.rotation_type_on(@date) == "fixed" }
    assigned_ids = @assignments.values.flatten
    moves = @assignments.flat_map do |post_id, ids|
      from_key = @key_by_post[post_id.to_i]
      ids.map { |staff_id| [ staff_id, post_id, from_key ] }
    end
    # 待機の人は、今入っている班の待機メンバーから、別の班の待機メンバーへ移す
    moves += (@staffs.map(&:id) - assigned_ids).map { |staff_id| [ staff_id, nil, @destination_keys[staff_id] ] }

    best = nil
    moves.each do |staff_id, from_post_id, from_key|
      staff = @staffs.find { |s| s.id == staff_id }
      next if staff.nil? || breaks_a_count?(staff, from_post_id)

      targets.each do |to_key, to_post|
        next if to_key == from_key || (@shared_keys.include?(to_key) && @shared_keys.include?(from_key))
        # D(要注意人物)の人を、重要な配置場所のある班(共有するまとまり)へは移さない
        next if @score_book.caution?(staff) && important_key?(to_key)

        trial, trial_standby = trial_move(staff_id, from_post_id, to_key, to_post)
        units = units_for(trial, trial_standby)
        next if short_of_seats?(units) && !short_of_seats?(@units)

        value = spread(units)
        best = { staff_id:, from_key:, to_key:, units:, value: } if best.nil? || value < best[:value]
      end
    end
    return nil unless best && current - best[:value] >= MIN_IMPROVEMENT

    Suggestion.new(staff: @staffs.find { |staff| staff.id == best[:staff_id] },
                   from_label: best[:from_key] ? unit_label(best[:from_key]) : "待機",
                   to_label: unit_label(best[:to_key]), before: extremes(@units), after: extremes(best[:units]))
  end

  # その班(休憩回しを共有する班は、共有するまとまり全体)に重要な配置場所があるか
  def important_key?(key)
    keys = @shared_keys.include?(key) ? @shared_keys : [ key ]
    @posts.any? { |post| keys.include?(@key_by_post[post.id]) && post.important? }
  end

  # A以上の人を移すと、元の配置場所の「A以上◯人」が足りなくなるか
  def breaks_a_count?(staff, from_post_id)
    return false unless from_post_id && @score_book.a_or_above?(staff)

    post = @posts.find { |p| p.id.to_s == from_post_id.to_s }
    need = post&.min_a_count.to_i
    need.positive? && @assignments[from_post_id].count { |id| (s = @staffs.find { |x| x.id == id }) && @score_book.a_or_above?(s) } - 1 < need
  end

  # 割り当て済みの人は移す先の配置場所へ、待機の人は移す先の班の待機メンバーへ移した形
  def trial_move(staff_id, from_post_id, to_key, to_post)
    trial = @assignments.transform_values(&:dup)
    trial_standby = @standby.transform_values { |ids| ids - [ staff_id ] }
    if from_post_id
      trial[from_post_id].delete(staff_id)
      (trial[to_post.id.to_s] ||= []) << staff_id
    else
      (trial_standby[RotationScheduleGenerator.cluster_id(to_key)] ||= []) << staff_id
    end
    [ trial, trial_standby ]
  end

  def unit_label(key) = (@shared_keys.include?(key) ? @units[:shared] : @units[key])&.label
end
