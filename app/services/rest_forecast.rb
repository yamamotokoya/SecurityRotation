# 自動配置画面で、時間割を作る前に班ごとの休憩の見込みを出す。
#
# 休憩の偏りは「班に何人入れるか」の段階で生まれる(班の中では、余っている人が順番に
# 休むので公平)。時間割を作るときと同じ振り分け(RotationScheduleGenerator.build_cluster_data)
# で各班の人数を見積もり、休憩の割合 (人数 − 席) ÷ 人数 を出す。
# 偏りが大きければ、1人を別の班へ移す・待機の人を入れる、のうち差がいちばん縮まる1手を提案する。
#
# 「配置場所は固定」の班(RotationGroup#stays_put?)は、コマの刻みがそろう班どうしを1つのまとまり
# (SharedReliefScheduler.stay_bundles)として見込みを出す。待機の人はそのまとまりの休憩回しになる
# (Unit#stay・Destination#stay が true。行き先の kind は班をまたぐ休憩回しと同じ :shared)。
#
# 休憩回しを共有するまとまり(現場の設定 Site#shared_relief が入=標準の日。コマの刻みごとに分かれる。
# SharedReliefScheduler.shared_bundles)は、まとまりごとに1つの見込み([:shared, まとまりの番号])にする。
# 待機の人をどのまとまりへ回すかは、時間割を作るときと同じ振り分け(RotationScheduleGenerator.distribute_relievers!)で決める。
class RestForecast
  # 提案するのは、休憩の割合の差がこれ以上縮まるときだけ
  MIN_IMPROVEMENT = 5

  # stay: 「配置場所は固定」のまとまり
  Unit = Struct.new(:label, :people, :seats, :fixed, :shared, :stay, keyword_init: true) do
    def rate = people.positive? ? (([ people - seats, 0 ].max * 100.0) / people).round : 0
    def no_relief? = !fixed && rate.zero?
  end

  # drop_to: 名札を落とす欄の data-drag-id(standby:班のID / unassigned)。drop_label: その欄の言い方
  Suggestion = Struct.new(:staff, :from_label, :to_label, :drop_to, :drop_label, :before, :after, keyword_init: true)

  # 待機の人が、時間割を作るときにどこへ回るか
  #   kind: :fill(席が足りない班を埋める) / :rest(その班の休憩要員) / :shared(班をまたぐ休憩回し)
  #   stay: true なら「配置場所は固定」の班の休憩回し(kind は :shared)
  Destination = Struct.new(:label, :kind, :stay, keyword_init: true)

  # standby: 待機の人を手で班に決めた分({ cluster_id => [スタッフID, ...] })
  # unassigned: 画面の待機の一覧に出ている人(WorkDay#unassigned_staff_ids)。ドラッグのときに今の班へ固定するのは
  #   この人たちだけなので、提案を試す計算もそれに合わせる(nil なら待機の人全員)
  # refill: true なら、配置場所の人を待機へ回して席が空く移し方も選ぶ(空いた席には apply で同じ班の待機の人を入れる)。
  #   自動配置の当てはめ(balance)だけで使う。手動の提案では、従ったあとに配置場所が空のまま残るので選ばない
  def initialize(posts, staffs, assignments, standby: {}, date: Current.work_date, unassigned: nil, refill: false)
    @posts = posts.to_a
    @unassigned = unassigned&.map(&:to_i)
    @refill = refill
    @staffs = staffs.to_a
    @assignments = (assignments || {}).transform_keys(&:to_s).transform_values { |ids| Array(ids).map(&:to_i) }
    @date = date
    @score_book = ScoreBook.new(@staffs, date)
    @key_by_post = @posts.to_h { |post| [ post.id, RotationScheduleGenerator.group_key_for(post, date) ] }
    @shared_bundles, @stay_bundles = find_shared_keys
    @shared_keys = @shared_bundles.flatten(1)
    shared_ids = (@shared_keys + @stay_bundles.flatten(1)).map { |key| RotationScheduleGenerator.cluster_id(key) }
    @standby = (standby || {}).reject { |cluster, _| shared_ids.include?(cluster) }.transform_values { |ids| Array(ids).map(&:to_i) }
    @destinations = {}
    @units = units_for(@assignments, @standby, track: true)
  end

  # 自動配置の直後に、提案が出なくなるまで提案の移し方(待機の欄へ入れる)を当てはめる。
  # ドラッグで移したときと同じ形で当てはめるので、当てはめたあとの画面には提案が出ない。
  # 差が実際に縮んだときだけ続け、多くても出勤の人数ぶんで止める。
  # 戻り値: [割り当て, 待機の一覧, 待機の班, 当てはめた提案の一覧, 待機から配置場所へ入れた人 [[配置場所ID, スタッフID], ...]]
  def self.balance(posts, staffs, assignments, unassigned:, standby: {}, date: Current.work_date)
    applied = []
    filled = []
    staffs.to_a.size.times do
      forecast = new(posts, staffs, assignments, standby:, date:, unassigned:, refill: true)
      suggestion = forecast.suggestion
      break unless suggestion && suggestion.after.reduce(:-) < suggestion.before.reduce(:-)

      assignments, unassigned, standby, moved_in = forecast.apply(suggestion, unassigned, standby)
      applied << suggestion
      filled.concat(moved_in)
    end
    [ assignments, unassigned, standby, applied, filled ]
  end

  # 提案のとおりに名札を待機の欄へ落とした形(RotationsController#update と同じ)。
  # ほかの待機の人を今の班に固定してから、その人を配置場所・待機の班から外して、落とした欄へ入れる
  def apply(suggestion, unassigned, standby)
    staff_id = suggestion.staff.id
    unassigned = unassigned.map(&:to_i)
    standby = (standby || {}).transform_values { |ids| Array(ids).map(&:to_i) }
    standby_cluster_ids.each do |id, cluster|
      next unless unassigned.include?(id)
      next if standby.values.flatten.include?(id)

      (standby[cluster] ||= []) << id
    end
    standby.each_value { |ids| ids.delete(staff_id) }
    from_post_id, = @assignments.find { |_, ids| ids.include?(staff_id) }
    assignments = @assignments.transform_values { |ids| ids - [ staff_id ] }
    unassigned << staff_id unless unassigned.include?(staff_id)
    # 配置場所から外して足りなくなったら、同じ班の待機の人をその配置場所に入れる(人数は同じ。カードを空けない)
    moved_in = []
    if from_post_id && (post = @posts.find { |p| p.id.to_s == from_post_id })
      fillers_for(post).first([ post.required_count.to_i - assignments[from_post_id].size, 0 ].max).each do |filler|
        standby.each_value { |ids| ids.delete(filler.id) }
        unassigned.delete(filler.id)
        assignments[from_post_id] << filler.id
        moved_in << [ from_post_id, filler.id ]
      end
    end
    (standby[suggestion.drop_to.delete_prefix("standby:")] ||= []) << staff_id if suggestion.drop_to.start_with?("standby:")
    [ assignments, unassigned, standby.reject { |_, ids| ids.empty? }, moved_in ]
  end

  # 待機の人が今入る班の cluster_id({ スタッフID => cluster_id })。班をまたぐ休憩回しの人は含めない
  # (班のカードの待機の欄に出る人だけ。「配置場所は固定」・班をまたぐ休憩回しの班や固定配置の空いた席を埋める人は、
  # 手で班に決められない(時間割を作るときも使わない)ので含めない)
  def standby_cluster_ids
    @destination_keys.filter_map do |staff_id, key|
      [ staff_id, RotationScheduleGenerator.cluster_id(key) ] if card_standby_key?(key)
    end.to_h
  end

  # その配置場所が入る班の cluster_id(自動配置画面の待機メンバーの欄の行き先に使う)
  def cluster_id_for(post) = RotationScheduleGenerator.cluster_id(@key_by_post[post.id])

  # 待機の人の行き先(割り当て済みの人や、出勤していない人は nil)
  def destination_for(staff) = @destinations[staff.id]

  # 待機の人の名札を、班(単独の配置場所)のカードの待機の欄に出すか。
  # 班をまたぐ休憩回し・「配置場所は固定」のまとまり・固定配置のカードには待機の欄が無いので、そこへ回る人
  # (空いた席を埋める人を含む)は「待機（休憩を回す人）」の欄に出す。どちらか一方にだけ出るように、ここで決める
  def card_standby?(staff) = card_standby_key?(@destination_keys[staff.id])

  # その配置場所の班へ、待機から入る人 [[スタッフ, kind], ...]。
  # 班をまたぐ休憩回しの人は特定の班に入らないので、ここには含めない
  def standby_members_for(post)
    key = @key_by_post[post.id]
    @destination_keys.filter_map { |staff_id, k| [ @staffs.find { |s| s.id == staff_id }, @destinations[staff_id].kind ] if k == key }
  end

  def shared? = @shared_keys.any?

  # その日に「配置場所は固定」の班があるか
  def stay? = @stay_bundles.any?

  # その配置場所が「配置場所は固定」の班に入っているか
  def stay_post?(post) = stay_unit_key(@key_by_post[post.id]).present?

  # 「配置場所は固定」のまとまりに重要な配置場所があり、そこの休憩回しに評価 D(要注意人物)の人が
  # 入るときの知らせ。休憩回しの人は、持ち場の人が休むコマにまとまりのどの配置場所へも入るので、
  # 班をまたぐ休憩回し(①)と同じ考えで知らせる(自動配置画面の重要な配置場所の知らせに足す)
  def stay_caution_texts
    @stay_bundles.each_with_index.filter_map do |keys, i|
      important = @posts.select { |post| keys.include?(@key_by_post[post.id]) && post.important? }
      next if important.empty?

      cautious = @destination_keys.select { |_, key| key == [ :stay, i ] }.keys
        .filter_map { |staff_id| @staffs.find { |s| s.id == staff_id } }.select { |staff| @score_book.caution?(staff) }
      next if cautious.empty?

      label = @units[[ :stay, i ]]&.label
      "「#{label}」のローテーション（配置場所は固定）には重要な配置場所「#{important.map(&:name).join('」「')}」があり、" \
        "要注意（D）の#{cautious.map { |staff| "#{staff.name}さん" }.join('、')}が休憩回しで入ります。"
    end
  end

  # その配置場所の班が、休憩回しを班をまたいで共有する班か(「配置場所は固定」の班も、
  # 休憩回しの人は特定の班に入らないので含める)
  def shared_post?(post) = @shared_keys.include?(@key_by_post[post.id]) || stay_unit_key(@key_by_post[post.id]).present?

  # その配置場所が入る班の見込み(共有する班は、共有するまとまり全体の見込み)
  def for_post(post) = @units[unit_key(@key_by_post[post.id])]

  def suggestion
    return @suggestion if defined?(@suggestion)

    @suggestion = best_move
  end

  private

  # track: true のときは、待機の人の行き先も覚える(提案のために何度も試す計算では覚えない)
  def units_for(assignments, standby, track: false)
    cluster_data, surplus_ids, relievers, stay_relievers = cluster_state(assignments, standby)
    if track
      track_destinations(cluster_data, surplus_ids, relievers, assignments, stay_relievers)
      @coverage = coverage(cluster_data, relievers, stay_relievers)
    end
    build_units(cluster_data, relievers, stay_relievers)
  end

  # 時間割を作るときと同じ振り分けで、各班の人と、班をまたぐ休憩回し・「配置場所は固定」の休憩回しの人を出す
  def cluster_state(assignments, standby)
    cluster_data, surplus = RotationScheduleGenerator.build_cluster_data(@posts, @staffs, assignments, score_book: @score_book,
                                                                         date: @date, hold_surplus: true, standby:)
    surplus_ids = surplus.map(&:id)
    stay_bundles = @stay_bundles.map { |keys| keys & cluster_data.keys }
    shared_bundles = @shared_bundles.map { |keys| keys & cluster_data.keys }
    relievers, stay_relievers = RotationScheduleGenerator.distribute_relievers!(cluster_data, surplus, shared_bundles:,
                                                                                stay_bundles:, qualifications: qualification_context)
    [ cluster_data, surplus_ids, relievers, stay_relievers ]
  end

  def build_units(cluster_data, relievers, stay_relievers)
    stay_bundles = @stay_bundles.map { |keys| keys & cluster_data.keys }
    units = cluster_data.each_with_object({}) do |(key, data), result|
      next if @shared_keys.include?(key) || stay_unit_key(key)

      result[key] = Unit.new(label: label_for(key, data), people: data[:staffs].size, seats: data[:required_count], fixed: data[:type] == "fixed", shared: false)
    end
    @shared_bundles.each_with_index do |keys, i|
      keys &= cluster_data.keys
      next if keys.empty?

      bundle_data = cluster_data.values_at(*keys)
      # まとまりが2つ以上の日は、どのまとまりかが分かるように名前を足す
      label = "休憩回しを共有するまとまり"
      label += "（#{keys.map { |key| label_for(key, cluster_data[key]) }.join('・')}）" if @shared_bundles.size >= 2
      units[[ :shared, i ]] = Unit.new(label:, people: bundle_data.sum { |d| d[:staffs].size } + relievers[i].size,
                                       seats: bundle_data.sum { |d| d[:required_count] }, fixed: false, shared: true)
    end
    stay_bundles.each_with_index do |keys, i|
      bundle_data = cluster_data.values_at(*keys)
      next if bundle_data.empty?

      units[[ :stay, i ]] = Unit.new(label: keys.map { |key| label_for(key, cluster_data[key]) }.join("・"),
                                     people: bundle_data.sum { |d| d[:staffs].size } + stay_relievers[i].size,
                                     seats: bundle_data.sum { |d| d[:required_count] }, fixed: false, shared: keys.size >= 2, stay: true)
    end
    units
  end

  # 振り分けたあと、その人がどの見込み(@units のキー)に入るか。どこにも入らなければ nil
  def landed_unit(staff_id, cluster_data, relievers, stay_relievers)
    i = relievers.index { |list| list.any? { |staff| staff.id == staff_id } }
    return [ :shared, i ] if i

    i = stay_relievers.index { |list| list.any? { |staff| staff.id == staff_id } }
    return [ :stay, i ] if i

    key = cluster_data.find { |_, data| data[:staffs].any? { |staff| staff.id == staff_id } }&.first
    key && unit_key(key)
  end

  # 「配置場所は固定」のまとまりの見込みのキー(そのまとまりに入っていなければ nil)
  def stay_unit_key(key)
    i = @stay_bundles.index { |keys| keys.include?(key) }
    [ :stay, i ] if i
  end

  # 休憩回しを共有するまとまりの見込みのキー(そのまとまりに入っていなければ nil)
  def shared_unit_key(key)
    i = @shared_bundles.index { |keys| keys.include?(key) }
    [ :shared, i ] if i
  end

  def unit_key(key) = shared_unit_key(key) || stay_unit_key(key) || key

  # 班に入る待機の人のうち、席の不足を埋める人を :fill、残りを :rest(休憩要員)とする
  def track_destinations(cluster_data, _surplus_ids, relievers, assignments, stay_relievers = [])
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
    relievers.each_with_index do |bundle_relievers, i|
      bundle_relievers.each do |staff|
        @destination_keys[staff.id] = [ :shared, i ]
        @destinations[staff.id] = Destination.new(label: "休憩回し", kind: :shared)
      end
    end
    # 「配置場所は固定」の休憩回しは、どのまとまりに入るかを [:stay, まとまりの番号] で覚える
    stay_relievers.each_with_index do |bundle_relievers, i|
      bundle_relievers.each do |staff|
        @destination_keys[staff.id] = [ :stay, i ]
        @destinations[staff.id] = Destination.new(label: "休憩回し", kind: :shared, stay: true)
      end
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
    shared = SharedReliefScheduler.shared_bundles(groups.values, @date).map { |bundle| groups.select { |_, group| bundle.include?(group) }.keys }
    # 単独で使う日の配置場所は、同じ名前の班でも「配置場所は固定」で回さない
    stay_groups = groups.select { |key, _| key.first == "multi_post" }.values
    bundles = SharedReliefScheduler.stay_bundles(stay_groups, @date).map { |bundle| groups.select { |_, group| bundle.include?(group) }.keys }
    [ shared, bundles ]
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

  # 1人を別の班へ移す・待機の人を入れる、のうち差がいちばん縮まる1手。
  # 提案は、名札のドラッグでそのとおりにできる移し方だけにする。配置場所のカードは、人がいると
  # 落とした名札と入れ替わる(人数が変わらない)ので、移す先は「待機の欄」にする:
  #   - 班の中で休憩を回す班・単独の配置場所 … その班(配置場所)のカードの待機の欄(standby:班のID)
  #   - 班をまたぐ休憩回し・「配置場所は固定」のまとまり … 「待機（休憩を回す人）」の欄(unassigned)。
  #     そこへ入れた人がどこへ回るかは時間割を作るときの振り分けで決まるので、試した結果、
  #     そのまとまりへ回るときだけ提案する
  # 試す計算は RotationsController#update と同じ形にする(ほかの待機の人は今の班に固定してから動かす)。
  # なので、提案に従って移すと、見込みは提案の数字(after)になる
  def best_move
    current = spread(@units)
    return nil if current < MIN_IMPROVEMENT

    assigned_ids = @assignments.values.flatten
    moves = @assignments.flat_map do |post_id, ids|
      from_key = @key_by_post[post_id.to_i]
      ids.map { |staff_id| [ staff_id, post_id, from_key && unit_key(from_key) ] }
    end
    # 待機の人は、今入っている班の待機の欄(または「待機（休憩を回す人）」の欄)から移す
    moves += (@staffs.map(&:id) - assigned_ids).map { |staff_id| [ staff_id, nil, standby_unit(staff_id) ] }

    best = nil
    moves.each do |staff_id, from_post_id, from_unit|
      staff = @staffs.find { |s| s.id == staff_id }
      next if staff.nil? || breaks_a_count?(staff, from_post_id) || leaves_post_short?(from_post_id)

      drop_targets.each do |drop_to, to_unit|
        # 今いる欄・今いる班へ移しても何も変わらない
        next if from_post_id.nil? && drop_to == standby_drop_id(staff_id)
        next if to_unit && to_unit == from_unit

        trial, trial_standby = trial_move(staff_id, from_post_id, drop_to)
        cluster_data, _, relievers, stay_relievers = cluster_state(trial, trial_standby)
        landed = landed_unit(staff_id, cluster_data, relievers, stay_relievers)
        # 「待機（休憩を回す人）」の欄へ入れた人は、まとまりの休憩回しになるときだけ提案する
        next if landed.nil? || landed == from_unit || (to_unit && landed != to_unit) || (to_unit.nil? && !pool_unit?(landed))
        # D(要注意人物)の人を、重要な配置場所のある班(共有するまとまり)へは移さない
        next if @score_book.caution?(staff) && important_unit?(landed)
        # 班の中で回す班へは、NGペアの相手がいる班へ入れない(「配置場所は固定」・班をまたぐ休憩回しは、
        # 時間割を作るときに相手のいる持ち場へ入れないので、ここでは止めない)
        next if !pool_unit?(landed) && ng_with?(staff_id, cluster_data[landed][:staffs])
        # 資格者が足りなくなる移し方はしない(資格の要る席の人・休憩回しに残した資格者を動かさない)
        next if coverage_drops?(coverage(cluster_data, relievers, stay_relievers))

        units = build_units(cluster_data, relievers, stay_relievers)
        next if short_of_seats?(units) && !short_of_seats?(@units)

        value = spread(units)
        # 縮み方が同じなら、配置場所にいる人より待機の人を選ぶ(配置場所の顔ぶれを変えずに済む)
        rank = [ value, from_post_id ? 1 : 0 ]
        best = { staff_id:, from_unit:, landed:, drop_to:, units:, value:, rank: } if best.nil? || (rank <=> best[:rank]).negative?
      end
    end
    return nil unless best && current - best[:value] >= MIN_IMPROVEMENT

    to_label = best[:units][best[:landed]]&.label
    Suggestion.new(staff: @staffs.find { |staff| staff.id == best[:staff_id] },
                   from_label: best[:from_unit] ? @units[best[:from_unit]]&.label : "待機",
                   to_label:, drop_to: best[:drop_to],
                   drop_label: best[:drop_to] == "unassigned" ? "「待機（休憩を回す人）」の欄" : "「#{to_label}」の待機の欄",
                   before: extremes(@units), after: extremes(best[:units]))
  end

  # 名札を落とせる待機の欄と、そこへ入れた人が入る見込みのキー([data-drag-id, Unit のキー])。
  # 「待機（休憩を回す人）」の欄は、どのまとまりへ回るかは振り分けで決まるので nil
  def drop_targets
    @drop_targets ||= begin
      keys = @key_by_post.values.uniq.reject { |key| @shared_keys.include?(key) || stay_unit_key(key) || fixed_key?(key) }
      lists = keys.map { |key| [ "standby:#{RotationScheduleGenerator.cluster_id(key)}", key ] }
      lists << [ "unassigned", nil ] if shared? || stay?
      lists
    end
  end

  def card_standby_key?(key)
    return false if key.nil? || pool_unit?(key)

    !@shared_keys.include?(key) && !stay_unit_key(key) && !fixed_key?(key)
  end

  # 固定配置(交代なし)には休憩要員を入れないので、待機の欄も無い
  def fixed_key?(key) = @posts.find { |post| @key_by_post[post.id] == key }&.rotation_type_on(@date) == "fixed"

  # 班をまたぐ休憩回し・「配置場所は固定」のまとまり(「待機（休憩を回す人）」の欄から回る先)か
  def pool_unit?(unit) = unit.is_a?(Array) && unit.first.in?(%i[shared stay])

  # 待機の人が今入っている見込みのキー(どこにも入らなければ nil)
  def standby_unit(staff_id)
    key = @destination_keys[staff_id]
    return nil if key.nil?
    return key if pool_unit?(key)

    unit_key(key)
  end

  # 待機の人の名札が今出ている欄(班のカードの待機の欄か、「待機（休憩を回す人）」の欄)
  def standby_drop_id(staff_id)
    cluster = standby_cluster_ids[staff_id]
    cluster ? "standby:#{cluster}" : "unassigned"
  end

  # その見込み(共有するまとまり全体)に重要な配置場所があるか
  def important_unit?(unit)
    keys = if pool_unit?(unit) && unit.first == :shared then @shared_bundles[unit.last]
    elsif pool_unit?(unit) then @stay_bundles[unit.last]
    else [ unit ]
    end
    @posts.any? { |post| keys.include?(@key_by_post[post.id]) && post.important? }
  end

  # 余った人の振り分けで使う資格の決まりと帳面。提案のために何度も試すので、1回だけ作る
  def qualification_context = (@qualification_context ||= RotationScheduleGenerator.qualification_context(@posts, @staffs))

  def ng_pairs = (@ng_pairs ||= NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set)

  def ng_with?(staff_id, others) = others.any? { |other| ng_pairs.include?([ staff_id, other.id ]) }

  # 見込みごと・資格ごとに、資格者が何人いるか({ [Unit のキー, 資格ID] => 人数 })。
  # 要る人数(資格の要る席の数。「配置場所は固定」のまとまりは休憩回しの資格者1人を足す)で頭打ちにする
  def coverage(cluster_data, relievers, stay_relievers)
    requirements = qualification_context.requirements
    book = qualification_context.book
    people = Hash.new { |h, k| h[k] = [] }
    cluster_data.each { |key, data| people[unit_key(key)].concat(data[:staffs]) }
    relievers.each_with_index { |list, i| people[[ :shared, i ]].concat(list) }
    stay_relievers.each_with_index { |list, i| people[[ :stay, i ]].concat(list) }
    needed = Hash.new(0)
    @posts.each do |post|
      requirements.fetch(post.id, []).each { |req| needed[[ unit_key(@key_by_post[post.id]), req.qualification_id ]] += req.required_count }
    end
    needed.to_h do |(unit, qid), count|
      count += 1 if pool_unit?(unit) && unit.first == :stay
      [ [ unit, qid ], [ people[unit].count { |staff| book.qualified?(staff, qid) }, count ].min ]
    end
  end

  def coverage_drops?(trial) = @coverage.any? { |key, count| trial.fetch(key, 0) < count }

  # 配置場所の人を移すと、その配置場所の人数が必要人数より少なくなるか。
  # 自動配置の当てはめ(refill)では、同じ班の待機の人で埋まれば移してよい(apply でその人を配置場所に入れる)
  def leaves_post_short?(from_post_id)
    return false unless from_post_id

    post = @posts.find { |p| p.id.to_s == from_post_id.to_s }
    return false if post.nil?

    short = post.required_count.to_i - (@assignments[from_post_id].size - 1)
    short.positive? && (!@refill || fillers_for(post).size < short)
  end

  # その配置場所の班の待機の人(席を埋めるのに使える人。D の人は後ろ)
  def fillers_for(post)
    key = @key_by_post[post.id]
    @destination_keys.select { |_, k| k == key }.keys.filter_map { |id| @staffs.find { |s| s.id == id } }
      .sort_by { |staff| @score_book.caution?(staff) ? 1 : 0 }
  end

  # A以上の人を移すと、元の配置場所の「A以上◯人」が足りなくなるか
  def breaks_a_count?(staff, from_post_id)
    return false unless from_post_id && @score_book.a_or_above?(staff)

    post = @posts.find { |p| p.id.to_s == from_post_id.to_s }
    need = post&.min_a_count.to_i
    need.positive? && @assignments[from_post_id].count { |id| (s = @staffs.find { |x| x.id == id }) && @score_book.a_or_above?(s) } - 1 < need
  end

  # 名札を drop_to の欄(待機の欄)へ落とした形。RotationsController#update と同じく、ほかの待機の人は
  # 今の班に固定してから(pin_current_standby!)、その人を配置場所・待機の欄から外して、落とした欄へ入れる
  def trial_move(staff_id, from_post_id, drop_to)
    trial = @assignments.transform_values(&:dup)
    trial_standby = @standby.transform_values(&:dup)
    pinned = trial_standby.values.flatten
    standby_cluster_ids.each do |id, cluster|
      next if @unassigned && !@unassigned.include?(id)

      (trial_standby[cluster] ||= []) << id unless pinned.include?(id)
    end
    trial_standby.each_value { |ids| ids.delete(staff_id) }
    trial[from_post_id].delete(staff_id) if from_post_id
    if drop_to.start_with?("standby:")
      (trial_standby[drop_to.delete_prefix("standby:")] ||= []) << staff_id
    end
    [ trial, trial_standby ]
  end
end
