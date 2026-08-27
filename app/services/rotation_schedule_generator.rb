class RotationScheduleGenerator
  def initialize(rotation_group, assignments: nil)
    @group = rotation_group
    @staffs = rotation_group.staffs.to_a
    @posts = rotation_group.posts.to_a
    @assignments = assignments || {}
  end

  def call
    return false if @staffs.empty? || @posts.empty?

    ScheduleSlot.transaction do
      @group.schedule_slots.destroy_all
      generate_all_slots
    end
    true
  end

  private

  def generate_all_slots
    time_slots = calculate_time_slots
    return if time_slots.empty?

    # ポストを回転グループ単位にまとめる
    post_groups = @posts.group_by { |p| group_key_for(p) }

    # フリースタッフ（まだ画面で個別に固定指定されていないスタッフ）のプールを作成
    already_assigned_ids = @assignments.values.flatten.map(&:to_i).uniq
    unassigned_staffs = @staffs.reject { |s| already_assigned_ids.include?(s.id) }

    # グループごとの管理用ハッシュの初期化
    group_data = {}
    post_groups.each do |key, posts|
      assigned = posts.flat_map { |p| @assignments[p.id.to_s] || @assignments[p.id] || [] }.map(&:to_i).uniq
      group_staffs = @staffs.select { |s| assigned.include?(s.id) }
      req_count = posts.sum { |p| p.required_count.presence || 1 }

      group_data[key] = {
        posts: posts,
        staffs: group_staffs,
        required_count: req_count,
        type: posts.first.rotation_type.presence || "multi_post"
      }
    end

    # ----------------------------------------------------
    # Step 1: 各グループの「最低必要人数」を満たすようプールから補充
    # (スコア要件に関わらず、まずは必須人数を全グループに埋める)
    # ----------------------------------------------------
    group_data.each do |_key, data|
      missing_count = data[:required_count] - data[:staffs].size
      if missing_count > 0 && unassigned_staffs.any?
        # 要求スコアが高いポストが含まれるグループに、高スコアスタッフを優先充当
        sorted_pool = unassigned_staffs.sort_by { |s| -get_staff_score(s) }
        added = sorted_pool.shift(missing_count)
        
        data[:staffs].concat(added)
        added.each { |s| unassigned_staffs.delete(s) }
      end
    end

    # ----------------------------------------------------
    # Step 2: 残った余剰メンバーを各グループへ「均等」に休憩回し要員として分配
    # (スコアに関係なく、全員に休憩が発生するように巡回分配)
    # ----------------------------------------------------
    while unassigned_staffs.any?
      # 最も余剰率（配属人数 ÷ 必要人数）が低いグループを選択して1人ずつ分配
      target_group = group_data.values.min_by do |data|
        data[:staffs].size.to_f / [data[:required_count], 1].max
      end

      break unless target_group

      next_staff = unassigned_staffs.shift
      target_group[:staffs] << next_staff
    end

    # ----------------------------------------------------
    # Step 3: 各グループごとに時間割（スロット）を生成
    # ----------------------------------------------------
    group_data.each do |_key, data|
      create_slots_for_group(data[:type], data[:posts], data[:staffs], time_slots)
    end
  end

  def group_key_for(post)
    type = post.rotation_type.presence || "multi_post"
    code = post.rotation_group_code.presence

    case type
    when "multi_post"
      [type, code || "SINGLE_POST_#{post.id}"]
    else
      [type, "SINGLE_POST_#{post.id}"]
    end
  end

  def create_slots_for_group(type, posts, staffs, time_slots)
    return if staffs.empty?

    # スコア順に並べておく（表示・ローテーションの基準化）
    staffs = staffs.sort_by { |s| -get_staff_score(s) }

    # 役割配列（勤務枠 ＋ 余剰休憩枠）の構築
    role_sequence = []
    posts.each do |post|
      req = post.required_count.presence || 1
      req.times { role_sequence << { type: :duty, post: post } }
    end

    # 余剰人数を休憩/待機枠として末尾に追加
    surplus_count = staffs.size - role_sequence.size
    surplus_count.times do |i|
      slot_type = (i == 0) ? :standby : :rest
      role_sequence << { type: slot_type, post: nil }
    end

    total_roles = role_sequence.size

    # 時間コマごとに循環（ローテーション）
    time_slots.each_with_index do |(start_time, end_time), slot_idx|
      staffs.each_with_index do |staff, staff_idx|
        role_idx = (type == "fixed") ? staff_idx : (staff_idx - slot_idx) % total_roles
        assigned_role = role_sequence[role_idx] || { type: :rest, post: nil }

        create_slot(
          staff, 
          assigned_role[:post], 
          start_time, 
          end_time, 
          assigned_role[:type]
        )
      end
    end
  end

  def get_staff_score(staff)
    if staff.respond_to?(:today_score) && staff.today_score.present?
      staff.today_score
    elsif staff.respond_to?(:score_adjustment) && staff.score_adjustment.present?
      staff.score_adjustment
    elsif staff.respond_to?(:score) && staff.score.present?
      staff.score
    else
      0
    end
  end

  def create_slot(staff, post, start_time, end_time, slot_type)
    return unless staff

    @group.schedule_slots.create!(
      staff: staff,
      post: post,
      start_time: start_time,
      end_time: end_time,
      slot_type: slot_type
    )
  end

  def calculate_time_slots
    slots = []
    base_date = Date.today
    group_start = @group.start_time || Time.zone.parse("08:00")
    group_end   = @group.end_time || Time.zone.parse("17:00")

    current = Time.zone.local(base_date.year, base_date.month, base_date.day, group_start.hour, group_start.min)
    end_t   = Time.zone.local(base_date.year, base_date.month, base_date.day, group_end.hour, group_end.min)

    rules = @group.rotation_group_time_rules.to_a

    while current < end_t
      active_rule = rules.find do |r|
        r_start = Time.zone.local(base_date.year, base_date.month, base_date.day, r.start_time.hour, r.start_time.min)
        r_end   = Time.zone.local(base_date.year, base_date.month, base_date.day, r.end_time.hour, r.end_time.min)
        current >= r_start && current < r_end
      end

      duration = active_rule ? active_rule.slot_duration_minutes : @group.slot_duration_minutes

      nxt = current + duration.minutes
      nxt = end_t if nxt > end_t

      slots << [current, nxt]
      current = nxt
    end

    slots
  end
end