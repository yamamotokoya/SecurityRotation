class RotationsController < ApplicationController
  def show
    # 時間割グループが存在しない場合は初期グループを作成
    @rotation_group = RotationGroup.first_or_create!(
      name: "本日の時間割グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30
    )

    @posts = Post.all

    # 本日の出勤データがない場合は全隊員を対象にするフォールバック処理
    today_staff_ids = WorkHistory.where(work_date: Date.today).pluck(:staff_id)
    @today_staffs = today_staff_ids.present? ? Staff.where(id: today_staff_ids) : Staff.all

    @assignments = session[:assignments] || {}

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
    today_staff_ids = WorkHistory.where(work_date: Date.today).pluck(:staff_id)
    staffs = today_staff_ids.present? ? Staff.where(id: today_staff_ids).to_a : Staff.all.to_a
    posts = Post.all.to_a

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

def update
    slot_id        = params[:slot_id]
    target_slot_id = params[:target_slot_id]
    to_id          = params[:to_id]

    dragged_slot = ScheduleSlot.find_by(id: slot_id)
    unless dragged_slot
      render json: { status: "error", message: "対象の枠が見つかりませんでした" }, status: :not_found
      return
    end

    target_post_id = (to_id == "unassigned" || to_id.blank?) ? nil : to_id

    ActiveRecord::Base.transaction do
      if target_slot_id.present?
        target_slot = ScheduleSlot.find_by(id: target_slot_id)
        if target_slot
          # 2人の配置場所（post_id）を相互入れ替え
          from_post_id = dragged_slot.post_id
          dragged_slot.update!(post_id: target_slot.post_id)
          target_slot.update!(post_id: from_post_id)
        else
          dragged_slot.update!(post_id: target_post_id)
        end
      else
        dragged_slot.update!(post_id: target_post_id)
      end
    end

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
end  
