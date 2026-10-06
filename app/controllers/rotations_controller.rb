class RotationsController < ApplicationController

  def show
    # 時間割グループが存在しない場合は初期グループを作成
    @rotation_group = RotationGroup.first_or_create!(
      name: "本日の時間割グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30
    )

    @posts = Post.for_rotation.active_on(Date.current)

    # 本日「出勤」登録されているスタッフのみを対象にする（未登録なら対象0人）
    @today_staffs = Staff.attending_on(Date.today)

    # ★ 追加: STEP1「本日必要な配置場所」・STEP2「出勤スタッフ」の完了状況を
    # この画面にカードで表示するための母数。実際の登録・切り替え作業は
    # 配置場所一覧・スタッフ一覧の各ページで行い、終わったらこの画面に戻る。
    @total_posts_for_rotation = Post.for_rotation.count
    @total_staffs = Staff.count

    @assignments = session[:assignments] || {}

    # ★ 追加: 自動割り当て実行後に、配置場所一覧・スタッフ一覧で本日の
    # 必要/出勤状況を変更すると、@assignments(session)はその変更前の
    # ままになる。新しく「本日必要」になったポストは@assignmentsにキーが
    # 無いため、カード上は「配置0名・不足あり」と表示され、まるで割り当てに
    # 失敗したかのように見えてしまう(実際はまだ一度も割り当てを試みて
    # いないだけ)。再実行が必要なことが伝わるよう、ズレを検知しておく。
    @assignments_stale = @assignments.present? &&
      @posts.any? { |post| !@assignments.key?(post.id.to_s) }

    if defined?(NgPair)
      pairs = NgPair.all.map do |p|
        { a: p.staff_id, b: p.ng_staff_id, reason: p.reason }
      end
      @ng_pairs_json = pairs.to_json
    else
      @ng_pairs_json = "[]"
    end
  end

  def create
    staffs = Staff.attending_on(Date.today).to_a
    posts = Post.for_rotation.active_on(Date.current).to_a

    policy = params[:policy] || "target_just"
    session[:last_policy] = policy

    assignments, available_staffs = case policy
    when "target_just"
      allocate_target_just(posts, staffs)
    when "balanced_pair"
      allocate_balanced_pair(posts, staffs)
    when "reserve_veteran"
      allocate_reserve_veteran(posts, staffs)
    when "reserve_rookie"
      allocate_reserve_rookie(posts, staffs)
    else
      allocate_target_just(posts, staffs)
    end

    session[:unassigned_staff_ids] = available_staffs.map(&:id)
    session[:assignments] = assignments

    policy_names = {
      "target_just"     => "🎯 目標スコアぴったり",
      "balanced_pair"   => "⚖️ ペア重視",
      "reserve_veteran" => "🛡️ とにかくベテラン温存",
      "reserve_rookie"  => "🔥 重要ポスト最優先"
    }

    redirect_to rotation_path, notice: "「#{policy_names[policy]}」方針で自動割り当てを実行しました！"
  end

  # ★ 完全セッション対応の移動・入れ替え処理
  def update
    staff_id        = (params[:staff_id] || params[:slot_id]).to_i
    target_staff_id = params[:target_slot_id].presence&.to_i
    from_id         = params[:from_id].to_s
    to_id           = params[:to_id].to_s

    if staff_id.zero?
      render json: { status: "error", message: "対象のスタッフIDが不正です" }, status: :bad_request
      return
    end

    # セッションデータ読み込み＆型整理（ポストIDは文字列、スタッフIDは数値）
    assignments = (session[:assignments] || {}).transform_keys(&:to_s)
    unassigned  = (session[:unassigned_staff_ids] || []).map(&:to_i)

    assignments.each do |post_id, staff_ids|
      assignments[post_id] = Array(staff_ids).map(&:to_i)
    end

    # 削除用ヘルパー関数
    remove_staff = lambda do |s_id, p_id|
      if p_id == "unassigned" || p_id.blank?
        unassigned.delete(s_id)
      elsif assignments[p_id]
        assignments[p_id].delete(s_id)
      end
    end

    # 追加用ヘルパー関数
    add_staff = lambda do |s_id, p_id|
      if p_id == "unassigned" || p_id.blank?
        unassigned << s_id unless unassigned.include?(s_id)
      else
        assignments[p_id] ||= []
        assignments[p_id] << s_id unless assignments[p_id].include?(s_id)
      end
    end

    # 交換（スワップ）判定
    if target_staff_id.present? && target_staff_id != staff_id
      remove_staff.call(staff_id, from_id)
      remove_staff.call(target_staff_id, to_id)

      add_staff.call(staff_id, to_id)
      add_staff.call(target_staff_id, from_id)
    else
      # 単体移動
      remove_staff.call(staff_id, from_id)
      add_staff.call(staff_id, to_id)
    end

    # セッション更新保存
    session[:assignments] = assignments
    session[:unassigned_staff_ids] = unassigned

    render json: { status: "success" }
  rescue => e
    Rails.logger.error("Rotation Update Error: #{e.message}")
    render json: { status: "error", message: e.message }, status: :internal_server_error
  end

  private

  def can_assign?(already_assigned_staffs, candidate_staff)
    already_assigned_staffs.none? { |assigned| candidate_staff.ng_with?(assigned) }
  end

  def staff_score(staff)
    staff.respond_to?(:today_score) ? staff.today_score : (staff.score_adjustment || 0)
  end

  def allocate_target_just(posts, staffs)
    assignments = posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
    available = staffs.dup

    sorted_posts = posts.sort_by { |p| - ((p.min_score || 0).to_f / [p.required_count, 1].max) }

    sorted_posts.each do |post|
      req_count = post.required_count
      target_score = post.min_score || 0
      next if req_count <= 0 || available.empty?

      current_assigned = []
      req_count.times do
        break if available.empty?
        current_score = current_assigned.sum { |s| staff_score(s) }
        needed_score = target_score - current_score
        remaining_slots = req_count - current_assigned.size

        valid_candidates = available.select { |s| can_assign?(current_assigned, s) }
        break if valid_candidates.empty?
        if needed_score > 0
          ideal_score = needed_score.to_f / remaining_slots
          suitable = valid_candidates.select { |s| staff_score(s) >= ideal_score }
          chosen = suitable.min_by { |s| staff_score(s) } || valid_candidates.max_by { |s| staff_score(s) }
        else
          chosen = valid_candidates.min_by { |s| staff_score(s) }
        end

        current_assigned << chosen
        available.delete(chosen)
      end
      assignments[post.id.to_s] = current_assigned.map(&:id)
    end

    [assignments, available]
  end

  def allocate_balanced_pair(posts, staffs)
    assignments = posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
    available = staffs.dup

    posts.each do |post|
      req_count = post.required_count
      next if req_count <= 0 || available.empty?

      current_assigned = []
      req_count.times do
        break if available.empty?

        valid_candidates = available.select { |s| can_assign?(current_assigned, s) }
        break if valid_candidates.empty?

        chosen = current_assigned.size.even? ? valid_candidates.max_by { |s| staff_score(s) } : valid_candidates.min_by { |s| staff_score(s) }
        current_assigned << chosen
        available.delete(chosen)
      end
      assignments[post.id.to_s] = current_assigned.map(&:id)
    end

    [assignments, available]
  end

  def allocate_reserve_veteran(posts, staffs)
    assignments = posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
    available = staffs.dup

    posts.each do |post|
      req_count = post.required_count
      next if req_count <= 0 || available.empty?

      current_assigned = []
      req_count.times do
        break if available.empty?

        valid_candidates = available.select { |s| can_assign?(current_assigned, s) }
        break if valid_candidates.empty?

        chosen = valid_candidates.min_by { |s| staff_score(s) }
        current_assigned << chosen
        available.delete(chosen)
      end
      assignments[post.id.to_s] = current_assigned.map(&:id)
    end

    [assignments, available]
  end

  def allocate_reserve_rookie(posts, staffs)
    assignments = posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
    available = staffs.dup

    sorted_posts = posts.sort_by { |p| - (p.min_score || 0) }

    sorted_posts.each do |post|
      req_count = post.required_count
      next if req_count <= 0 || available.empty?

      current_assigned = []
      req_count.times do
        break if available.empty?

        valid_candidates = available.select { |s| can_assign?(current_assigned, s) }
        break if valid_candidates.empty?

        chosen = valid_candidates.max_by { |s| staff_score(s) }
        current_assigned << chosen
        available.delete(chosen)
      end
      assignments[post.id.to_s] = current_assigned.map(&:id)
    end

    [assignments, available]
  end

  def format_time(time_obj)
    return "" if time_obj.nil?
    if time_obj.respond_to?(:strftime)
      time_obj.strftime("%H:%M")
    else
      str = time_obj.to_s
      str.match?(/\A\d:\d{2}\z/) ? "0#{str}" : str
    end
  end
end

# class RotationsController < ApplicationController

#   def show
#     # 時間割グループが存在しない場合は初期グループを作成
#     @rotation_group = RotationGroup.first_or_create!(
#       name: "本日の時間割グループ",
#       start_time: Time.zone.parse("08:00"),
#       end_time: Time.zone.parse("17:00"),
#       slot_duration_minutes: 30
#     )

#     @posts = Post.all

#     # 本日の出勤データがない場合は全スタッフを対象にするフォールバック処理
#     today_staff_ids = WorkHistory.where(work_date: Date.today).pluck(:staff_id)
#     @today_staffs = today_staff_ids.present? ? Staff.where(id: today_staff_ids) : Staff.all

#     @assignments = session[:assignments] || {}

#     if defined?(NgPair)
#       pairs = NgPair.all.map do |p|
#         { a: p.staff_id, b: p.ng_staff_id, reason: p.reason }
#       end
#       @ng_pairs_json = pairs.to_json
#     else
#       @ng_pairs_json = "[]"
#     end
#   end

#   def create
#     today_staff_ids = WorkHistory.where(work_date: Date.today).pluck(:staff_id)
#     staffs = today_staff_ids.present? ? Staff.where(id: today_staff_ids).to_a : Staff.all.to_a
#     posts = Post.all.to_a

#     policy = params[:policy] || "target_just"
#     session[:last_policy] = policy

#     assignments, available_staffs = case policy
#     when "target_just"
#       allocate_target_just(posts, staffs)
#     when "balanced_pair"
#       allocate_balanced_pair(posts, staffs)
#     when "reserve_veteran"
#       allocate_reserve_veteran(posts, staffs)
#     when "reserve_rookie"
#       allocate_reserve_rookie(posts, staffs)
#     else
#       allocate_target_just(posts, staffs)
#     end

#     session[:unassigned_staff_ids] = available_staffs.map(&:id)
#     session[:assignments] = assignments

#     policy_names = {
#       "target_just"     => "🎯 目標スコアぴったり",
#       "balanced_pair"   => "⚖️ ペア重視",
#       "reserve_veteran" => "🛡️ とにかくベテラン温存",
#       "reserve_rookie"  => "🔥 重要ポスト最優先"
#     }

#     redirect_to rotation_path, notice: "「#{policy_names[policy]}」方針で自動割り当てを実行しました！"
#   end

#   def update
#     slot_id        = params[:slot_id]
#     target_slot_id = params[:target_slot_id]
#     to_id          = params[:to_id] # "unassigned" または post_id
#     cascade        = params[:cascade].nil? ? true : (params[:cascade] == true || params[:cascade] == "true")

#     dragged_slot = ScheduleSlot.find_by(id: slot_id)
#     unless dragged_slot
#       render json: { status: "error", message: "対象の枠が見つかりませんでした" }, status: :not_found
#       return
#     end

#     target_post_id = (to_id == "unassigned" || to_id.blank?) ? nil : to_id

#     ActiveRecord::Base.transaction do
#       target_slot = ScheduleSlot.find_by(id: target_slot_id) if target_slot_id.present?

#       # 💡 補正: 枠内にドロップして target_slot_id が直接取れなかった場合、移動先にいる人を自動特定
#       if target_slot.nil? && to_id.present?
#         target_slot = ScheduleSlot.where(rotation_group_id: dragged_slot.rotation_group_id)
#                                   .where(start_time: dragged_slot.start_time)
#                                   .where(post_id: target_post_id)
#                                   .where.not(id: dragged_slot.id)
#                                   .first
#       end

#       if target_slot.present?
#         staff_a_id = dragged_slot.staff_id
#         staff_b_id = target_slot.staff_id

#         if staff_a_id.present? && staff_b_id.present? && staff_a_id != staff_b_id
#           if cascade
#             # 💡 連動(cascade)処理：
#             # 入れ替え元・入れ替え先のうち早い方の時間帯(min_time)以降の全スロット（配置・待機含む）で
#             # スタッフA と スタッフB の割り当てを丸ごとスワップ（総入れ替え）する
#             time_a_str = format_time(dragged_slot.start_time)
#             time_b_str = format_time(target_slot.start_time)
#             min_time_str = [time_a_str, time_b_str].min

#             all_slots = ScheduleSlot.where(rotation_group_id: dragged_slot.rotation_group_id)

#             # min_time 以降（入れ替え元のコマ・入れ替え先のコマ・それ以降の全時間帯）のスロットを対象にする
#             target_slots = all_slots.select do |s|
#               format_time(s.start_time) >= min_time_str
#             end

#             target_slots.each do |slot|
#               if slot.staff_id == staff_a_id
#                 slot.update!(staff_id: staff_b_id)
#               elsif slot.staff_id == staff_b_id
#                 slot.update!(staff_id: staff_a_id)
#               end
#             end
#           else
#             # 連動なしの場合（単発のコマ交換）
#             from_post_id = dragged_slot.post_id
#             dragged_slot.update!(post_id: target_slot.post_id)
#             target_slot.update!(post_id: from_post_id)
#           end
#         end

#       else
#         # 移動先に誰もいない場合（単体の枠移動）
#         dragged_slot.update!(post_id: target_post_id)
#       end
#     end

#     render json: { status: "success" }
#   rescue => e
#     Rails.logger.error("Rotation Update Error: #{e.message}")
#     render json: { status: "error", message: e.message }, status: :internal_server_error
#   end

#   private

#   def can_assign?(already_assigned_staffs, candidate_staff)
#     already_assigned_staffs.none? { |assigned| candidate_staff.ng_with?(assigned) }
#   end

#   def staff_score(staff)
#     staff.respond_to?(:today_score) ? staff.today_score : (staff.score_adjustment || 0)
#   end

#   def allocate_target_just(posts, staffs)
#     assignments = posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
#     available = staffs.dup

#     sorted_posts = posts.sort_by { |p| - ((p.min_score || 0).to_f / [p.required_count, 1].max) }

#     sorted_posts.each do |post|
#       req_count = post.required_count
#       target_score = post.min_score || 0
#       next if req_count <= 0 || available.empty?

#       current_assigned = []
#       req_count.times do
#         break if available.empty?
#         current_score = current_assigned.sum { |s| staff_score(s) }
#         needed_score = target_score - current_score
#         remaining_slots = req_count - current_assigned.size

#         valid_candidates = available.select { |s| can_assign?(current_assigned, s) }
#         break if valid_candidates.empty?
#         if needed_score > 0
#           ideal_score = needed_score.to_f / remaining_slots
#           suitable = valid_candidates.select { |s| staff_score(s) >= ideal_score }
#           chosen = suitable.min_by { |s| staff_score(s) } || valid_candidates.max_by { |s| staff_score(s) }
#         else
#           chosen = valid_candidates.min_by { |s| staff_score(s) }
#         end

#         current_assigned << chosen
#         available.delete(chosen)
#       end
#       assignments[post.id.to_s] = current_assigned.map(&:id)
#     end

#     [assignments, available]
#   end

#   def allocate_balanced_pair(posts, staffs)
#     assignments = posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
#     available = staffs.dup

#     posts.each do |post|
#       req_count = post.required_count
#       next if req_count <= 0 || available.empty?

#       current_assigned = []
#       req_count.times do
#         break if available.empty?

#         valid_candidates = available.select { |s| can_assign?(current_assigned, s) }
#         break if valid_candidates.empty?

#         chosen = current_assigned.size.even? ? valid_candidates.max_by { |s| staff_score(s) } : valid_candidates.min_by { |s| staff_score(s) }
#         current_assigned << chosen
#         available.delete(chosen)
#       end
#       assignments[post.id.to_s] = current_assigned.map(&:id)
#     end

#     [assignments, available]
#   end

#   def allocate_reserve_veteran(posts, staffs)
#     assignments = posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
#     available = staffs.dup

#     posts.each do |post|
#       req_count = post.required_count
#       next if req_count <= 0 || available.empty?

#       current_assigned = []
#       req_count.times do
#         break if available.empty?

#         valid_candidates = available.select { |s| can_assign?(current_assigned, s) }
#         break if valid_candidates.empty?

#         chosen = valid_candidates.min_by { |s| staff_score(s) }
#         current_assigned << chosen
#         available.delete(chosen)
#       end
#       assignments[post.id.to_s] = current_assigned.map(&:id)
#     end

#     [assignments, available]
#   end

#   def allocate_reserve_rookie(posts, staffs)
#     assignments = posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
#     available = staffs.dup

#     sorted_posts = posts.sort_by { |p| - (p.min_score || 0) }

#     sorted_posts.each do |post|
#       req_count = post.required_count
#       next if req_count <= 0 || available.empty?

#       current_assigned = []
#       req_count.times do
#         break if available.empty?

#         valid_candidates = available.select { |s| can_assign?(current_assigned, s) }
#         break if valid_candidates.empty?

#         chosen = valid_candidates.max_by { |s| staff_score(s) }
#         current_assigned << chosen
#         available.delete(chosen)
#       end
#       assignments[post.id.to_s] = current_assigned.map(&:id)
#     end

#     [assignments, available]
#   end

#   # 時間の形式を "09:00" 形式に揃えて比較を確実にするヘルパー
#   def format_time(time_obj)
#     return "" if time_obj.nil?
#     if time_obj.respond_to?(:strftime)
#       time_obj.strftime("%H:%M")
#     else
#       str = time_obj.to_s
#       str.match?(/\A\d:\d{2}\z/) ? "0#{str}" : str
#     end
#   end

# end  

