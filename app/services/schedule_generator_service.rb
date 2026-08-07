class ScheduleGeneratorService
  def initialize(rotation_group)
    @group = rotation_group
    @staffs = rotation_group.staffs.to_a
    @posts = rotation_group.posts.to_a
  end

  def call
    return false if @staffs.empty?

    # 既存のコマをクリアして再作成
    ScheduleSlot.transaction do
      @group.schedule_slots.destroy_all
      generate_all_slots
    end
    true
  end

  private

  def generate_all_slots
    time_slots = calculate_time_slots
    staff_count = @staffs.size
    post_count = @posts.size

    time_slots.each_with_index do |(start_time, end_time), slot_idx|
      @staffs.each_with_index do |staff, staff_idx|

        # 種別ごとに配置ルールを判定
        slot_attrs = case @group.rotation_type
                     when "single_post"
                       # 1つのポストを順番に1人ずつ担当（残りは待機/休憩）
                       assign_single_post(staff_idx, slot_idx, staff_count)
                     when "multi_post"
                       # 複数ポストを順繰りに移動していく（押し出し循環）
                       assign_multi_post(staff_idx, slot_idx, staff_count, post_count)
                     when "fixed"
                       # 終日固定配置
                       assign_fixed(staff_idx, post_count)
                     end

        @group.schedule_slots.create!(
          staff: staff,
          start_time: start_time,
          end_time: end_time,
          slot_type: slot_attrs[:slot_type],
          post: slot_attrs[:post]
        )
      end
    end
  end

  # --- 配置アルゴリズム ---

  # 1. 単独ローテーション (1箇所を交代で守る)
  def assign_single_post(staff_idx, slot_idx, staff_count)
    # 今のコマの主担当インデックス
    duty_staff_idx = slot_idx % staff_count

    if staff_idx == duty_staff_idx
      { slot_type: :duty, post: @posts.first }
    elsif staff_idx == (duty_staff_idx + 1) % staff_count
      { slot_type: :standby, post: nil } # 次の交代要員（待機）
    else
      { slot_type: :rest, post: nil }    # それ以外は休憩
    end
  end

  # 2. 複数ポスト循環 (ポストA -> ポストB -> 待機 -> 休憩 を巡回)
  def assign_multi_post(staff_idx, slot_idx, staff_count, post_count)
    # 時間の経過（slot_idx）に伴い、担当する役割（role_idx）をずらしていく
    role_idx = (staff_idx - slot_idx) % staff_count

    if role_idx < post_count
      # ポスト配置
      { slot_type: :duty, post: @posts[role_idx] }
    elsif role_idx == post_count
      # ポストの直後は「待機」
      { slot_type: :standby, post: nil }
    else
      # 余剰人員は「休憩」
      { slot_type: :rest, post: nil }
    end
  end

  # 3. 完全固定 (終日配置)
  def assign_fixed(staff_idx, post_count)
    if staff_idx < post_count
      { slot_type: :duty, post: @posts[staff_idx] }
    else
      { slot_type: :rest, post: nil }
    end
  end

  # --- 時間枠（コマ）の分解処理（時間ルール例外にも対応） ---
  def calculate_time_slots
    slots = []
    current = @group.start_time
    group_end = @group.end_time

    rules = @group.rotation_group_time_rules.order(:start_time).to_a

    while current < group_end
      # 例外時間ルールの判定
      active_rule = rules.reverse.find { |r| current >= r.start_time }
      duration = active_rule ? active_rule.slot_duration_minutes : @group.slot_duration_minutes

      nxt = current + duration.minutes
      nxt = group_end if nxt > group_end

      slots << [current, nxt]
      current = nxt
    end

    slots
  end
end
