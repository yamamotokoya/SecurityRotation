# 休憩回しを班をまたいで共有して、その日の時間割を作る。
#
# これまでは班ごとに人数を振り分け、班の中だけで交代していたので、休憩の割合が
# 班の人数で決まってしまい、「1人で回す単独交代の班は交代なし」「3カ所を5人で
# 回す班は40%休憩」のように偏っていた。ここでは、各班に必要人数ぶんの「持ち場の人」
# を置き、余った人を「休憩回し」として班をまたいで動かす。
#
# コマごとに
#   1. これまでの休憩がいちばん少ない人から休ませる(全員の休憩がコマ1つ分の差以内にそろう)
#   2. 持ち場の人は自分の班の巡回順序どおりに回る
#   3. 空いた席に、働いている休憩回しの人(と例外配置で席を外された持ち場の人)を入れる
# 例外配置(ScheduleOverride)で決めた分は先に固定する。
#
# 共有するのは、固定配置でなく、コマの刻みが同じ班だけ(shared_groups で選ぶ)。
# 巡回順序に「休憩」の印がある班も共有する。共有する日は休憩の位置を自動で決めるので、
# 巡回順序の休憩の印は使わず、持ち場を回る順番だけを使う。
class SharedReliefScheduler
  Seat = Struct.new(:group, :post, :index, keyword_init: true)

  # groups: 共有する RotationGroup
  # regulars: { group_id => [スタッフ, ...] } 各班の持ち場の人(スコアの高い順)
  # relievers: 休憩回しの人
  # 班のメンバー(staffs_on)に、どちらにも入っていない人がいれば(あとから班に加えた人など)、
  # 休憩回しの人として扱う
  def initialize(groups, regulars:, relievers:, date: Current.work_date)
    @groups = groups.sort_by(&:id)
    @date = date
    @given_regulars = regulars.transform_keys(&:to_i)
    @relievers = relievers.uniq
    @warnings = []
  end

  attr_reader :warnings

  class << self
    # 時間割を作る班のうち、休憩回しを共有する班を選ぶ。固定配置でない班を、
    # コマの刻みが同じものどうしで束ね、いちばん多い束を使う。
    # 現場の設定で共有を使っていないとき(初め)や、2班以上そろわなければ共有しない(空の配列)
    def shared_groups(groups, date)
      return [] unless enabled?(groups)

      eligible = groups.reject(&:fixed?)
      by_grid = eligible.group_by { |group| RotationScheduleGenerator.new(group, date:).time_slots.map { |a, b| [ a.strftime("%H:%M"), b.strftime("%H:%M") ] } }
      by_grid.delete([])
      best = by_grid.values.max_by(&:size) || []
      best.size >= 2 ? best : []
    end

    # 現場の設定(Site#shared_relief)。小さい現場向けで、初めは班の中だけで回す
    def enabled?(groups) = (groups.filter_map(&:site).first || Current.site)&.shared_relief? || false

    # その日の共有の記録(WorkDay#shared_relief)
    def saved(site_id, date) = WorkDay.unscoped.find_by(site_id:, date:)&.shared_relief.presence || {}

    def save!(site_id, date, value)
      WorkDay.unscoped.find_or_create_by!(site_id:, date:).update!(shared_relief: value)
    end

    def shared_on?(group, date) = Array(saved(group.site_id, date)["group_ids"]).include?(group.id)

    # その日の時間割のうち、交代間隔や時間がほかの班とそろわず、休憩回しを共有できていない班。
    # 固定配置でない班が2つ以上あるときだけ返す(1班だけなら共有する相手がいない)
    def unshared_groups(groups, date)
      return [] unless enabled?(groups)

      candidates = groups.reject(&:fixed?)
      return [] if candidates.size < 2

      shared_ids = Array(saved(candidates.first.site_id, date)["group_ids"])
      candidates.reject { |group| shared_ids.include?(group.id) }
    end

    # 共有した班のどれか1つを作り直すときは、共有した班ごと作り直す(休憩回しが
    # 班をまたぐので、1つだけ作り直すと二重配置になる)。コマの刻みを変えるなどして
    # 共有から外れた班には、休憩回しの人を振り分け直して、班の中だけで回す
    def regenerate!(group, date)
      record = saved(group.site_id, date)
      groups = RotationGroup.where(id: record["group_ids"]).to_a
      regulars = Array(record["regulars"]).to_h { |gid, ids| [ gid.to_i, Staff.where(id: ids).index_by(&:id).values_at(*ids).compact ] }
      relievers = Staff.where(id: record["reliever_ids"]).to_a

      shared = shared_groups(groups, date)
      dropped = groups - shared
      if dropped.any?
        units = dropped.map { |g| { group: g, staffs: regulars.fetch(g.id, []).dup, required: g.posts.sum { |p| p.required_count.presence || 1 } } }
        units << { group: nil, staffs: shared.flat_map { |g| regulars.fetch(g.id, []) }, required: shared.sum { |g| g.posts.sum { |p| p.required_count.presence || 1 } } } if shared.any?
        pool = relievers.dup
        relievers = []
        while (staff = pool.shift)
          unit = units.min_by { |u| u[:staffs].size.to_f / [ u[:required], 1 ].max }
          unit[:staffs] << staff
          relievers << staff if unit[:group].nil?
        end
        save!(group.site_id, date, shared.any? ? record.merge("group_ids" => shared.map(&:id), "reliever_ids" => relievers.map(&:id)) : {})
        units.each do |unit|
          next unless unit[:group]

          unit[:group].set_staffs_on!(date, unit[:staffs].map(&:id))
          RotationScheduleGenerator.new(unit[:group], date:).call
        end
      end
      return dropped.include?(group) if shared.empty?

      new(shared, regulars: regulars.slice(*shared.map(&:id)), relievers:, date:).call
    end
  end

  def call
    @time_slots = RotationScheduleGenerator.new(@groups.first, date: @date).time_slots
    return false if @time_slots.empty?

    prepare_people
    return false if @people.empty?

    ScheduleSlot.transaction do
      @groups.each { |group| group.slots_on(@date).destroy_all }
      @time_slots.each_with_index { |(start_time, end_time), t| schedule_slot_time(t, start_time, end_time) }
      write_memberships
      self.class.save!(@groups.first.site_id, @date,
        "group_ids" => @groups.map(&:id),
        "regulars" => @regulars.to_h { |group, staffs| [ group.id.to_s, staffs.map(&:id) ] },
        "reliever_ids" => @floaters.map(&:id))
    end
    true
  end

  private

  def prepare_people
    @seats_by_group = @groups.to_h { |group| [ group, seats_for(group) ] }
    @regulars = {}
    extras = []
    @groups.each do |group|
      given = @given_regulars.fetch(group.id, [])
      seats = @seats_by_group[group]
      @regulars[group] = given.first(seats.size)
      extras.concat(given.drop(seats.size))
    end
    # 班のメンバーなのにどちらにも入っていない人(あとから班に加えた人など)も休憩回しにする。
    # ただし、共有していない班にその日入っている人(共有から外れた班へ配り直した人など)は除く
    known_ids = (@regulars.values.flatten + @relievers + extras).map(&:id)
    elsewhere_ids = RotationGroupStaff.where(work_date: @date).where.not(rotation_group_id: @groups.map(&:id)).pluck(:staff_id)
    extras.concat(@groups.flat_map { |group| group.staffs_on(@date).to_a }.uniq.reject { |staff| known_ids.include?(staff.id) || elsewhere_ids.include?(staff.id) })
    @floaters = (@relievers + extras).uniq
    @people = (@regulars.values.flatten + @floaters).uniq

    @home_group = @regulars.flat_map { |group, staffs| staffs.map { |staff| [ staff.id, group ] } }.to_h
    @rests = Hash.new(0)
    @streak = Hash.new(0)
    @previous_seat = {}
    @slots_written = Hash.new { |h, k| h[k] = [] }

    @overrides = @groups.flat_map { |group| group.overrides_on(@date).to_a }
      .index_by { |override| [ override.staff_id, override.start_time.strftime("%H:%M") ] }
    @requirements = QualificationBook.requirements_by_post(@seats_by_group.values.flatten.map { |seat| seat.post.id }.uniq)
    @qualification_book = QualificationBook.new(@people)
    @ng_pairs = NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set
  end

  # 班の巡回順序から、休憩を除いた席(必要人数ぶん)を並べる
  def seats_for(group)
    posts = group.posts.to_a
    by_id = posts.index_by(&:id)
    group.normalized_sequence_items(posts).filter_map { |item| by_id[item["post_id"]] if item["type"] == "post" }
      .flat_map { |post| Array.new(post.required_count.presence || 1) { post } }
      .each_with_index.map { |post, index| Seat.new(group:, post:, index:) }
  end

  def schedule_slot_time(t, start_time, end_time)
    time_key = start_time.strftime("%H:%M")
    filled = {} # seat => staff
    busy = {}   # staff => [group, post, slot_type]

    # 1. 例外配置で決めた分を先に入れる
    @people.each do |staff|
      override = @overrides[[ staff.id, time_key ]]
      next unless override

      if override.rest?
        busy[staff] = [ override.rotation_group, nil, :rest ]
      else
        seat = free_seats(t, filled).find { |s| s.post.id == override.post_id }
        filled[seat] = staff if seat
        busy[staff] = [ seat&.group || override.rotation_group, override.post, :duty ]
      end
    end

    # 2. 休ませる人を決める(休憩が少ない人、続けて長く働いている人から)
    available = @people.reject { |staff| busy.key?(staff) }
    rest_count = [ available.size - free_seats(t, filled).size, 0 ].max
    resting = available.sort_by { |staff| [ @rests[staff.id], -@streak[staff.id], rest_order(staff, t) ] }.first(rest_count)
    workers = available - resting

    # 3. 持ち場の人は、空いていれば自分の班の巡回順序どおりの席へ
    floaters = []
    workers.each do |staff|
      seat = home_seat(staff, t)
      if seat && !filled.key?(seat)
        filled[seat] = staff
      else
        floaters << staff
      end
    end

    # 4. 空いた席を、休憩回しの人で埋める(資格が要る席から先に)
    free_seats(t, filled).sort_by { |seat| requirement_for(seat.post).empty? ? 1 : 0 }.each do |seat|
      staff = floaters.min_by { |candidate| fit_cost(candidate, seat, filled) }
      if staff
        filled[seat] = staff
        floaters.delete(staff)
      else
        @warnings << "#{time_key} の「#{seat.post.name}」に入れる人がいません"
      end
    end
    resting.concat(floaters) # 席が足りずに余った人は休憩
    satisfy_qualifications!(filled, resting, busy)

    filled.each { |seat, staff| record(staff, seat.group, seat.post, :duty, start_time, end_time, seat) }
    busy.each do |staff, (group, post, slot_type)|
      next if filled.value?(staff)

      record(staff, group, post, slot_type, start_time, end_time, nil)
    end
    resting.each { |staff| record(staff, nil, nil, :rest, start_time, end_time, nil) }
  end

  # 資格が必要な持ち場に、そのコマで資格者が足りなければ入れ替える。
  # まず働いている人どうしで席を入れ替え、それでも足りなければ休憩中の資格者と交代する。
  # 例外配置で決めた人は動かさない。NGペアが同じ持ち場になる入れ替えはしない
  def satisfy_qualifications!(filled, resting, busy)
    @seats_by_group.values.flatten.map(&:post).uniq.each do |post|
      requirement_for(post).each do |req|
        loop do
          seats = filled.keys.select { |seat| seat.post.id == post.id }
          break if seats.count { |seat| qualified?(filled[seat], req) } >= req.required_count

          target = seats.find { |seat| !qualified?(filled[seat], req) && !busy.key?(filled[seat]) }
          break unless target && swap_in_qualified!(filled, resting, busy, target, req)
        end
      end
    end
  end

  def swap_in_qualified!(filled, resting, busy, target, req)
    out = filled[target]
    donor = filled.find do |seat, staff|
      seat.post.id != target.post.id && !busy.key?(staff) && qualified?(staff, req) &&
        requirement_for(seat.post).none? { |r| qualified?(staff, r) && qualified_count(filled, seat.post, r) <= r.required_count } &&
        !ng_at?(staff, target.post, filled, except: out) && !ng_at?(out, seat.post, filled, except: staff)
    end
    if donor
      seat, staff = donor
      filled[seat] = out
      filled[target] = staff
      return true
    end

    stand_in = resting.select { |staff| !busy.key?(staff) && qualified?(staff, req) && !ng_at?(staff, target.post, filled, except: out) }
      .min_by { |staff| -@rests[staff.id] }
    return false unless stand_in

    resting.delete(stand_in)
    resting << out
    filled[target] = stand_in
    true
  end

  def qualified?(staff, req) = @qualification_book.qualified?(staff, req.qualification_id)

  def qualified_count(filled, post, req) = filled.count { |seat, staff| seat.post.id == post.id && qualified?(staff, req) }

  def ng_at?(staff, post, filled, except:)
    filled.any? { |seat, other| seat.post.id == post.id && other != except && @ng_pairs.include?([ staff.id, other.id ]) }
  end

  def free_seats(_t, filled) = @seats_by_group.values.flatten.reject { |seat| filled.key?(seat) }

  # 今までの生成と同じ向きで、時間が進むほど巡回順序を前へ進む
  def home_seat(staff, t)
    group = @home_group[staff.id]
    return unless group

    seats = @seats_by_group[group]
    seats[(t - @regulars[group].index(staff)) % seats.size]
  end

  # 同じ休憩数・同じ連続勤務の人どうしは、時間ごとに順番をずらして休ませる
  def rest_order(staff, t) = (@people.index(staff) - t) % @people.size

  def requirement_for(post) = @requirements.fetch(post.id, [])

  def fit_cost(staff, seat, filled)
    cost = 0
    previous = @previous_seat[staff.id]
    cost -= 100 if previous == seat
    cost -= 10 if previous&.group == seat.group
    requirement_for(seat.post).each do |req|
      cost += @qualification_book.qualified?(staff, req.qualification_id) ? -50 : 50
    end
    partners = filled.select { |other_seat, _| other_seat.post.id == seat.post.id }.values
    cost += 1000 if partners.any? { |other| @ng_pairs.include?([ staff.id, other.id ]) }
    cost
  end

  def record(staff, group, post, slot_type, start_time, end_time, seat)
    if slot_type == :rest
      @rests[staff.id] += 1
      @streak[staff.id] = 0
      @previous_seat.delete(staff.id)
    else
      @streak[staff.id] += 1
      @previous_seat[staff.id] = seat
    end
    @slots_written[staff.id] << { group:, post:, slot_type:, start_time:, end_time: }
  end

  # 休憩のコマは、持ち場の人は自分の班に、休憩回しの人はその日いちばん多く入った班に書く
  def write_memberships
    members = Hash.new { |h, k| h[k] = [] }
    @slots_written.each do |staff_id, slots|
      staff = @people.find { |person| person.id == staff_id }
      busiest = slots.filter_map { |slot| slot[:group] }.tally.max_by(&:last)&.first
      rest_group = @home_group[staff_id] || busiest || @groups.first

      slots.each do |slot|
        group = slot[:group] || rest_group
        group.schedule_slots.create!(work_date: @date, staff:, post: slot[:post], start_time: slot[:start_time],
                                     end_time: slot[:end_time], slot_type: slot[:slot_type])
        members[group] << staff.id
      end
    end
    @groups.each { |group| group.set_staffs_on!(@date, members[group].uniq) }
  end
end
