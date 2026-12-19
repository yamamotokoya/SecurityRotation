# 配置の画面で、時間割を作る前に班ごとの休憩の見込みを出す。
#
# 休憩の偏りは「班に何人入れるか」の段階で生まれる(班の中では、余っている人が順番に
# 休むので公平)。時間割を作るときと同じ振り分け(RotationScheduleGenerator.build_cluster_data)
# で各班の人数を見積もり、休憩の割合 (人数 − 延べの人数) ÷ 人数 を出す。
# 人数は時間で数える(Post の先頭の「必要な時間」): 画面の「必要人数」は同時に要る人数、休憩の割合は延べの人数
# (必要な時間だけ要る配置場所は、その時間の分だけ数える)。一日中の配置場所だけなら、どちらも必要人数の合計。
# どのローテーションにも組み込まない必要な時間のある配置場所(Post#open_on?)は、休憩中の人が入るので班に数えない
# (その分、時間割の休憩は見込みより少し減る)。休憩中の人を出せる配置場所が無い日(Post.relief_source_on?。作り手の決め 2026-12-11)は、
# 時間割と同じく、その配置場所を1つの班として数える(延べの人数は必要な時間の分だけ)。
# 必要な時間が1コマ以内の配置場所(Post#short_on?)は、交代なしの配置でも休憩中の人が入るので班に数えない(Post の先頭の (D))。
# 偏りが大きければ、1人を別の班へ移す・待機の人を入れる、のうち差がいちばん縮まる1手を提案する。
# ローテーションの中の特定時間の配置(Post#spot?。必要な時間が始業〜終業の50%以下)には名札が付かないので、
# 「名札を付ける人数」(regular_seats)は通常の配置だけで数える。待機から入る人のうち、この人数の不足を埋める人だけを
# 「必要人数が足りない分を埋める人」(:fill)にし、残り(特定時間の配置の分を含む)は休憩回し(:rest)にする。
# 画面の「必要人数」(seats。同時に要る人数)と休憩の割合(need。延べの人数)は、特定時間の配置の分も数えたまま
# (その時間は実際に人が要り、そのぶん休憩が減るため。ローテーションに入る人数もこれで決まる)。
# 休憩回しが「全体で回す」日は、特定時間の配置の分の待機の人も、特定のローテーションではなく全体の休憩回し(:shared)になる
# (RotationScheduleGenerator.build_cluster_data の shared_ids)。
#
# 休憩回しを共有するまとまり(現場の設定 Site#shared_relief が入=標準の日。コマの刻みごとに分かれる。
# SharedReliefScheduler.shared_bundles)は、まとまりごとに1つの見込み([:shared, まとまりの番号])にする。
# 待機の人をどのまとまりへ回すかは、時間割を作るときと同じ振り分け(RotationScheduleGenerator.distribute_relievers!)で決める。
#
# 交代なしの配置の必要な時間の外(RotationScheduleGenerator の先頭の「交代なしの配置の必要な時間の外」。2026-12-10):
# 休憩の時間を決めていない、一日中でない交代なしの配置の人は、時間割を作るときと同じく、余った人を配り終えてから
# 同じ振り分けでどこかの班(共有するまとまり)に足し、その班の人数に数える(lendable_fixed?)。
# その人は必要な時間のコマは交代なしの配置にいるので、そのぶん(必要な時間のコマ ÷ 班のコマ)を、入った班の延べの人数に足す
# (1人で丸1日いる人より休憩の見込みが少し下がる)。交代なしの配置の見込みは今までどおり(割合は出さない)で、
# 人がほかの班に入ることだけ覚える(Unit#lent。配置のカードの文)。
class RestForecast
  # 提案するのは、休憩の割合の差がこれ以上縮まるときだけ
  MIN_IMPROVEMENT = 5

  # seats: 同時に要る人数(画面の「必要人数」)。need: 延べで数えた平均の人数(休憩の割合に使う。一日中の配置場所だけなら seats と同じ)
  # regular_seats: 名札を付ける人数(通常の配置だけの同時に要る人数。特定時間の配置が無ければ seats と同じ)
  # lent: 交代なしの配置の人が、必要な時間の外はほかの班の交代・休憩回しに入る(先頭の「交代なしの配置の必要な時間の外」)
  Unit = Struct.new(:label, :people, :seats, :need, :fixed, :shared, :regular_seats, :lent, keyword_init: true) do
    def rate = people.positive? ? (([ people - (need || seats), 0 ].max * 100.0) / people).round : 0
    def no_relief? = !fixed && rate.zero?
  end

  # drop_to: 名札を落とす欄の data-drag-id(standby:班のID / unassigned)。drop_label: その欄の言い方
  Suggestion = Struct.new(:staff, :from_label, :to_label, :drop_to, :drop_label, :before, :after, keyword_init: true)

  # 待機の人が、時間割を作るときにどこへ回るか
  #   kind: :fill(席が足りない班を埋める) / :rest(その班の休憩要員) / :shared(班をまたぐ休憩回し)
  Destination = Struct.new(:label, :kind, keyword_init: true)

  # standby: 待機の人を手で班に決めた分({ cluster_id => [スタッフID, ...] })
  # unassigned: 画面の待機の一覧に出ている人(WorkDay#unassigned_staff_ids)。ドラッグのときに今の班へ固定するのは
  #   この人たちだけなので、提案を試す計算もそれに合わせる(nil なら待機の人全員)
  # refill: true なら、配置場所の人を待機へ回して席が空く移し方も選ぶ(空いた席には apply で同じ班の待機の人を入れる)。
  #   自動配置の当てはめ(balance)だけで使う。手動の提案では、従ったあとに配置場所が空のまま残るので選ばない
  def initialize(posts, staffs, assignments, standby: {}, date: Current.work_date, unassigned: nil, refill: false)
    @posts = posts.to_a
    @spans = {}
    @unassigned = unassigned&.map(&:to_i)
    @refill = refill
    @staffs = staffs.to_a
    @assignments = (assignments || {}).transform_keys(&:to_s).transform_values { |ids| Array(ids).map(&:to_i) }
    @date = date
    @score_book = ScoreBook.new(@staffs, date)
    @key_by_post = @posts.to_h { |post| [ post.id, RotationScheduleGenerator.group_key_for(post, date) ] }
    @shared_bundles = find_shared_keys
    @shared_keys = @shared_bundles.flatten(1)
    # どこにも組み込まない、必要な時間のある配置場所(休憩回しを共有するまとまりに入らないもの)は、専用の人を取らず、
    # 時間割を作るときに休憩中の人が入る(OpenPostFiller)。見込みの班には数えない
    sources = Post.open_sources(date, @posts)
    @open_posts = @posts.select { |post| post.open_on?(date, sources:) && !@shared_keys.include?(@key_by_post[post.id]) }
    @posts -= @open_posts
    @key_by_post = @key_by_post.except(*@open_posts.map(&:id))
    @shared_ids = @shared_keys.map { |key| RotationScheduleGenerator.cluster_id(key) }
    @standby = (standby || {}).reject { |cluster, _| @shared_ids.include?(cluster) }.transform_values { |ids| Array(ids).map(&:to_i) }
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
  # (班のカードの待機の欄に出る人だけ。班をまたぐ休憩回しの班や固定配置の空いた席を埋める人は、
  # 手で班に決められない(時間割を作るときも使わない)ので含めない)
  def standby_cluster_ids
    @destination_keys.filter_map do |staff_id, key|
      [ staff_id, RotationScheduleGenerator.cluster_id(key) ] if card_standby_key?(key)
    end.to_h
  end

  # 休憩回しを「全体で回す」日に、休憩回しを共有しないローテーション・交代ありの配置(どのまとまりにも入らないもの)。
  # 共有するのは、勤務時間が重なり、交代の区切りの時刻がそろうものどうしだけ(SharedReliefScheduler の先頭の「共有できる」)。
  # 早番だけ「40分ごと」と「30分ごと」のように間隔が違うと、全体で回すにしても、それぞれのローテーションの中だけで
  # 回ることになり、切り替えが効いていないように見える(作り手の声 2026-12-19。西園夜間開園)。配置の画面で理由を出すのに使う
  # (rotations/_relief_mode_switch)。交代なしの配置と、ほかに回るものが無い現場(1つだけ)は出さない。
  # 戻り値: [Unshared, ...]。minutes はそのローテーションの交代の間隔(分。いちばん多いコマの長さ)
  # interval_differs: ほかのローテーションと交代の間隔が違う(違わなければ、区切りの時刻か勤務時間がそろわない)
  Unshared = Struct.new(:group, :minutes, :interval_differs, keyword_init: true)
  def unshared_rotations
    return [] unless (Current.site || Site.new).shared_relief?

    keys = @key_by_post.values.uniq.reject { |key| fixed_key?(key) }
    return [] if keys.size < 2

    minutes = keys.to_h do |key|
      slots = @groups[key] ? SharedReliefScheduler.minute_slots(@groups[key], @date) : []
      [ key, slots.map { |from, to| to - from }.tally.max_by { |length, count| [ count, length ] }&.first ]
    end
    keys.reject { |key| @shared_keys.include?(key) || minutes[key].nil? }.map do |key|
      others = minutes.except(key).values.compact
      Unshared.new(group: @groups[key], minutes: minutes[key], interval_differs: others.any? && others.none?(minutes[key]))
    end
  end

  # その配置場所が入る班の cluster_id(配置の画面の待機メンバーの欄の行き先に使う)
  def cluster_id_for(post) = RotationScheduleGenerator.cluster_id(@key_by_post[post.id])

  # 待機の人の行き先(割り当て済みの人や、出勤していない人は nil)
  def destination_for(staff) = @destinations[staff.id]

  # 待機の人の名札を、班(単独の配置場所)のカードの待機の欄に出すか。
  # 班をまたぐ休憩回し・固定配置のカードには待機の欄が無いので、そこへ回る人
  # (空いた席を埋める人を含む)は「待機（休憩を回す人）」の欄に出す。どちらか一方にだけ出るように、ここで決める
  def card_standby?(staff) = card_standby_key?(@destination_keys[staff.id])

  # その配置場所の班へ、待機から入る人 [[スタッフ, kind], ...]。
  # 班をまたぐ休憩回しの人は特定の班に入らないので、ここには含めない
  def standby_members_for(post)
    key = @key_by_post[post.id]
    @destination_keys.filter_map { |staff_id, k| [ @staffs.find { |s| s.id == staff_id }, @destinations[staff_id].kind ] if k == key }
  end

  def shared? = @shared_keys.any?

  # どこにも組み込まない、必要な時間のある配置場所か(休憩中の人が入る。配置の画面のカードで、人数の不足として出さない)
  def open_post?(post) = @open_posts.any? { |open| open.id == post.id }

  # その配置場所の班が、休憩回しを班をまたいで共有する班か
  def shared_post?(post) = @shared_keys.include?(@key_by_post[post.id])

  # その配置場所が入る班の見込み(共有する班は、共有するまとまり全体の見込み)
  def for_post(post) = @units[unit_key(@key_by_post[post.id])]

  def suggestion
    return @suggestion if defined?(@suggestion)

    @suggestion = best_move
  end

  private

  # track: true のときは、待機の人の行き先も覚える(提案のために何度も試す計算では覚えない)
  def units_for(assignments, standby, track: false)
    cluster_data, surplus_ids, relievers, lent = cluster_state(assignments, standby)
    if track
      track_destinations(cluster_data, surplus_ids, relievers, assignments, lent)
      @coverage = coverage(cluster_data, relievers)
    end
    build_units(cluster_data, relievers, lent)
  end

  # 時間割を作るときと同じ振り分けで、各班の人と、班をまたぐ休憩回しの人を出す。
  # 交代なしの配置の人も、必要な時間の外は同じ振り分けでどこかの班に足す(RotationScheduleGenerator.call_grouped_by_code と同じ。先頭)。
  # lent: 足した人と、その人が入った見込みのキー・必要な時間の割合({ スタッフID => [Unit のキー, 割合] })
  def cluster_state(assignments, standby)
    cluster_data, surplus = RotationScheduleGenerator.build_cluster_data(@posts, @staffs, assignments, score_book: @score_book,
                                                                         date: @date, hold_surplus: true, standby:, spans: @spans,
                                                                         ng_pairs: rotation_ng_pairs, shared_ids: @shared_ids,
                                                                         regular_needs: (@regular_needs ||= {}))
    surplus_ids = surplus.map(&:id)
    shared_bundles = @shared_bundles.map { |keys| keys & cluster_data.keys }
    relievers = RotationScheduleGenerator.distribute_relievers!(cluster_data, surplus, shared_bundles:, qualifications: qualification_context,
                                                                ng_pairs: rotation_ng_pairs)
    homes = cluster_data.select { |key, data| lendable?(key, data) }.flat_map { |key, data| data[:staffs].map { |staff| [ staff, key ] } }.uniq(&:first)
    lent = {}
    if homes.any?
      RotationScheduleGenerator.distribute_relievers!(cluster_data, homes.map(&:first), shared_bundles:, qualifications: qualification_context,
                                                      ng_pairs: rotation_ng_pairs).each_with_index { |list, i| relievers[i].concat(list) }
      homes.each do |staff, home|
        i = relievers.index { |list| list.include?(staff) }
        key = i ? nil : cluster_data.find { |k, data| k != home && data[:staffs].include?(staff) }&.first
        lent[staff.id] = [ i ? [ :shared, i ] : unit_key(key), duty_share(home) ] if i || key
      end
    end
    [ cluster_data, surplus_ids, relievers, lent ]
  end

  # 必要な時間の外は、ほかの班の交代・休憩回しに入る交代なしの配置か(RotationScheduleGenerator.lendable_fixed?。1回だけ調べる)
  def lendable?(key, data)
    return false if data[:type] != "fixed" || data[:staffs].empty?

    (@lendable ||= {}).fetch(key) { @lendable[key] = RotationScheduleGenerator.lendable_fixed?(data, @groups[key], @date) }
  end

  # 交代なしの配置の班のコマのうち、必要な時間のコマの割合(その人が交代なしの配置にいる分)
  def duty_share(key)
    (@duty_shares ||= {})[key] ||= begin
      slots = RotationScheduleGenerator.slot_minutes(@groups[key], @date)
      minutes = ->(list) { list.sum { |from, to| to - from } }
      total = minutes.(slots)
      total.positive? ? minutes.(RotationScheduleGenerator.fixed_duty_slots(slots, @posts.select { |post| @key_by_post[post.id] == key })).fdiv(total) : 0
    end
  end

  def build_units(cluster_data, relievers, lent = {})
    # 交代なしの配置の人が必要な時間にいない分を、入った班の延べの人数に足す(先頭の「交代なしの配置の必要な時間の外」)
    extra = Hash.new(0)
    lent.each_value { |unit, share| extra[unit] += share }
    units = cluster_data.each_with_object({}) do |(key, data), result|
      next if @shared_keys.include?(key)

      result[key] = Unit.new(label: label_for(key, data), people: data[:staffs].size, seats: data[:required_count], need: data[:need] + extra[key],
                             fixed: data[:type] == "fixed", shared: false, regular_seats: regular_seats(key, data),
                             lent: data[:type] == "fixed" && data[:staffs].any? { |staff| lent.key?(staff.id) })
    end
    @shared_bundles.each_with_index do |keys, i|
      keys &= cluster_data.keys
      next if keys.empty?

      bundle_data = cluster_data.values_at(*keys)
      # まとまりが2つ以上の日は、どのまとまりかが分かるように名前を足す
      label = "休憩回しを共有するまとまり"
      label += "（#{keys.map { |key| label_for(key, cluster_data[key]) }.join('・')}）" if @shared_bundles.size >= 2
      units[[ :shared, i ]] = Unit.new(label:, people: bundle_data.sum { |d| d[:staffs].size } + relievers[i].size,
                                       seats: bundle_data.sum { |d| d[:required_count] }, need: bundle_data.sum { |d| d[:need] } + extra[[ :shared, i ]],
                                       fixed: false, shared: true, regular_seats: keys.sum { |key| regular_seats(key, cluster_data[key]) })
    end
    units
  end

  # 振り分けたあと、その人がどの見込み(@units のキー)に入るか。どこにも入らなければ nil
  def landed_unit(staff_id, cluster_data, relievers)
    i = relievers.index { |list| list.any? { |staff| staff.id == staff_id } }
    return [ :shared, i ] if i

    key = cluster_data.find { |_, data| data[:staffs].any? { |staff| staff.id == staff_id } }&.first
    key && unit_key(key)
  end

  # 休憩回しを共有するまとまりの見込みのキー(そのまとまりに入っていなければ nil)
  def shared_unit_key(key)
    i = @shared_bundles.index { |keys| keys.include?(key) }
    [ :shared, i ] if i
  end

  def unit_key(key) = shared_unit_key(key) || key

  # 名札を付ける人数(通常の配置だけの同時に要る人数。先頭)。特定時間の配置(Post#spot?)の分は数えない
  def regular_seats(key, data)
    @regular_seats ||= {}
    @regular_seats[key] ||= begin
      regular = data[:posts].reject { |post| spot_post?(post) }
      regular.size == data[:posts].size ? data[:required_count] : Post.peak_need(regular, *(@spans[key] ||= RotationScheduleGenerator.cluster_span(key, data[:posts], @date)))
    end
  end

  # ローテーションの中の特定時間の配置か(Post#spot?。1回だけ調べる)
  def spot_post?(post) = (@spot_ids ||= @posts.select { |p| p.spot?(@date) }.map(&:id).to_set).include?(post.id)

  # 班に入る待機の人のうち、名札を付ける人数(regular_seats)の不足を埋める人を :fill、残りを :rest(休憩要員)とする
  # (特定時間の配置の分の人は、名札が付かないので休憩回し。先頭)
  # 交代なしの配置の人(lent)は待機の人ではないので行き先を覚えず、ほかの班の名札の数にも数えない
  # (必要な時間はその班にいないので、名札の不足は待機の人で埋める)
  def track_destinations(cluster_data, _surplus_ids, relievers, assignments, lent = {})
    assigned_ids = assignments.values.flatten
    @destination_keys = {}
    cluster_data.each do |key, data|
      from_standby = data[:staffs].reject { |staff| assigned_ids.include?(staff.id) }
      seated = data[:staffs].count { |staff| assigned_ids.include?(staff.id) && (data[:type] == "fixed" || !lent.key?(staff.id)) }
      missing = [ regular_seats(key, data) - seated, 0 ].max
      from_standby.each_with_index do |staff, i|
        @destination_keys[staff.id] = key
        @destinations[staff.id] = Destination.new(label: label_for(key, data), kind: i < missing ? :fill : :rest)
      end
    end
    relievers.each_with_index do |bundle_relievers, i|
      bundle_relievers.each do |staff|
        next if lent.key?(staff.id)

        @destination_keys[staff.id] = [ :shared, i ]
        @destinations[staff.id] = Destination.new(label: "休憩回し", kind: :shared)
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
        RotationGroup.new(name:, rotation_type: key.first, start_time: (Current.site || Site.new).default_start_time, end_time: (Current.site || Site.new).default_end_time, slot_duration_minutes: 30)
      group.rotation_type = post.rotation_type_on(@date) if group.new_record?
      [ key, group ]
    end
    @groups = groups
    SharedReliefScheduler.shared_bundles(groups.values, @date).map { |bundle| groups.select { |_, group| bundle.include?(group) }.keys }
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
  #   - 班をまたぐ休憩回し … 「待機（休憩を回す人）」の欄(unassigned)。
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
        cluster_data, _, relievers, lent = cluster_state(trial, trial_standby)
        landed = landed_unit(staff_id, cluster_data, relievers)
        # 「待機（休憩を回す人）」の欄へ入れた人は、まとまりの休憩回しになるときだけ提案する
        next if landed.nil? || landed == from_unit || (to_unit && landed != to_unit) || (to_unit.nil? && !pool_unit?(landed))
        # D(要注意人物)の人を、重要な配置場所のある班(共有するまとまり)へは移さない
        next if @score_book.caution?(staff) && important_unit?(landed)
        # 班の中で回す班へは、NGペアの相手がいる班へ入れない(班をまたぐ休憩回しは、
        # 時間割を作るときに相手のいる持ち場へ入れないので、ここでは止めない)
        next if !pool_unit?(landed) && ng_with?(staff_id, cluster_data[landed][:staffs])
        # 資格者が足りなくなる移し方はしない(資格の要る席の人・休憩回しに残した資格者を動かさない)
        next if coverage_drops?(coverage(cluster_data, relievers))

        units = build_units(cluster_data, relievers, lent)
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
                   drop_label: best[:drop_to] == "unassigned" ? "「休憩回し」の欄" : "「#{to_label}」の休憩回しの欄",
                   before: extremes(@units), after: extremes(best[:units]))
  end

  # 名札を落とせる待機の欄と、そこへ入れた人が入る見込みのキー([data-drag-id, Unit のキー])。
  # 「待機（休憩を回す人）」の欄は、どのまとまりへ回るかは振り分けで決まるので nil
  def drop_targets
    @drop_targets ||= begin
      keys = @key_by_post.values.uniq.reject { |key| @shared_keys.include?(key) || fixed_key?(key) }
      lists = keys.map { |key| [ "standby:#{RotationScheduleGenerator.cluster_id(key)}", key ] }
      lists << [ "unassigned", nil ] if shared?
      lists
    end
  end

  def card_standby_key?(key)
    return false if key.nil? || pool_unit?(key)

    !@shared_keys.include?(key) && !fixed_key?(key)
  end

  # 固定配置(交代なし)には休憩要員を入れないので、待機の欄も無い
  def fixed_key?(key) = @posts.find { |post| @key_by_post[post.id] == key }&.rotation_type_on(@date) == "fixed"

  # 班をまたぐ休憩回し(「待機（休憩を回す人）」の欄から回る先)か
  def pool_unit?(unit) = unit.is_a?(Array) && unit.first == :shared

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
    keys = pool_unit?(unit) ? @shared_bundles[unit.last] : [ unit ]
    @posts.any? { |post| keys.include?(@key_by_post[post.id]) && post.important? }
  end

  # 余った人の振り分けで使う資格の決まりと帳面。提案のために何度も試すので、1回だけ作る
  def qualification_context = (@qualification_context ||= RotationScheduleGenerator.qualification_context(@posts, @staffs))

  # NGペアを同じローテーションに入れない現場の組(時間割を作るときと同じ振り分けにする。RotationScheduleGenerator.distribute_relievers!)
  def rotation_ng_pairs = (@rotation_ng_pairs ||= RotationScheduleGenerator.rotation_ng_pairs(@posts))

  def ng_pairs = (@ng_pairs ||= NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set)

  def ng_with?(staff_id, others) = others.any? { |other| ng_pairs.include?([ staff_id, other.id ]) }

  # 見込みごと・資格ごとに、資格者が何人いるか({ [Unit のキー, 資格ID] => 人数 })。
  # 要る人数(資格の要る席の数)で頭打ちにする
  def coverage(cluster_data, relievers)
    requirements = qualification_context.requirements
    book = qualification_context.book
    people = Hash.new { |h, k| h[k] = [] }
    cluster_data.each { |key, data| people[unit_key(key)].concat(data[:staffs]) }
    relievers.each_with_index { |list, i| people[[ :shared, i ]].concat(list) }
    needed = Hash.new(0)
    @posts.each do |post|
      requirements.fetch(post.id, []).each { |req| needed[[ unit_key(@key_by_post[post.id]), req.qualification_id ]] += req.required_count }
    end
    needed.to_h do |(unit, qid), count|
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
