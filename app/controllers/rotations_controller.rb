class RotationsController < ApplicationController

  def show
    # 時間割グループが存在しない場合は初期グループを作成
    @rotation_group = RotationGroup.first_or_create!(
      name: "本日の時間割グループ",
      start_time: Time.zone.parse("08:00"),
      end_time: Time.zone.parse("17:00"),
      slot_duration_minutes: 30
    )

    @posts = Post.for_rotation.active_on(Current.work_date).includes(:post_activations)

    # 本日「出勤」登録されているスタッフのみを対象にする（未登録なら対象0人）
    @today_staffs = Staff.attending_on(Current.work_date)

    # ★ 追加: STEP1「本日必要な配置場所」・STEP2「出勤スタッフ」の完了状況を
    # この画面にカードで表示するための母数。実際の登録・切り替え作業は
    # 配置場所一覧・スタッフ一覧の各ページで行い、終わったらこの画面に戻る。
    @total_posts_for_rotation = Post.for_rotation.count
    @total_staffs = Staff.in_current_site.count

    @work_day = Current.work_day
    @assignments = @work_day.assignments
    @assignment_notes = @work_day.assignment_notes

    # ★ 追加: ポストカード・待機エリアで使うスタッフとスコアをまとめて読み込む
    # (ポストごと・人ごとにSQLを発行しないため)
    shown_staff_ids = @assignments.values.flatten.map(&:to_i) + @work_day.unassigned_staff_ids.map(&:to_i)
    @staffs_by_id = Staff.where(id: shown_staff_ids).index_by(&:id)
    @score_book = ScoreBook.new(@staffs_by_id.values, Current.work_date)
    @qualification_book = QualificationBook.new(@staffs_by_id.values)
    @requirements_by_post = QualificationBook.requirements_by_post(@posts.map(&:id))
    # 時間割を作る前に、班ごとの休憩の見込みと、偏りを縮める提案を出す
    @rest_forecast = RestForecast.new(@posts, @today_staffs, @assignments, date: Current.work_date) if @assignments.present?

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
    if AttendanceLimit.new.exceeded?
      return redirect_to rotation_path, alert: AttendanceLimit.message + "出勤を#{Organization::FREE_ATTENDANCE_LIMIT}人までにしてから実行してください。"
    end

    staffs = Staff.attending_on(Current.work_date).to_a
    posts = Post.for_rotation.active_on(Current.work_date).to_a

    policy = params[:policy] || "target_just"

    # ★ 修正: 割り当て処理は StaffAllocator に移し、選んだ理由も記録する
    result = StaffAllocator.new(posts:, staffs:, policy:, date: Current.work_date).call

    # ★ 修正: 割り当て結果はセッションではなく、編集中の日付の WorkDay に保存する
    Current.work_day.update!(assignments: result.assignments, unassigned_staff_ids: result.unassigned.map(&:id),
                             policy: policy, assignment_notes: result.notes)

    policy_names = {
      "target_just"     => "🎯 目標スコアぴったり",
      "balanced_pair"   => "⚖️ ペア重視",
      "reserve_veteran" => "🛡️ とにかくベテラン温存",
      "reserve_rookie"  => "🔥 重要ポスト最優先"
    }

    redirect_to rotation_path, notice: "「#{policy_names[policy]}」方針で自動割り当てを実行しました！"
  end

  # ★ 移動・入れ替え処理(編集中の日付の WorkDay を更新する)
  def update
    staff_id        = (params[:staff_id] || params[:slot_id]).to_i
    target_staff_id = params[:target_slot_id].presence&.to_i
    from_id         = params[:from_id].to_s
    to_id           = params[:to_id].to_s

    if staff_id.zero?
      render json: { status: "error", message: "対象のスタッフIDが不正です" }, status: :bad_request
      return
    end

    # 保存済みデータ読み込み＆型整理（ポストIDは文字列、スタッフIDは数値）
    work_day    = Current.work_day
    assignments = work_day.assignments.transform_keys(&:to_s)
    unassigned  = work_day.unassigned_staff_ids.map(&:to_i)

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

    # ★ 追加: 動かした人の配置理由は「手動で変更」に置き換え、動かした
    # ポストの自動配置時の警告は、もう当てはまらないかもしれないので消す
    notes = work_day.assignment_notes.deep_dup
    moves = { staff_id => to_id }
    moves[target_staff_id] = from_id if target_staff_id.present? && target_staff_id != staff_id
    moves.each do |s_id, p_id|
      notes.each_value { |n| n["reasons"]&.delete(s_id.to_s) }
      next if p_id == "unassigned" || p_id.blank?

      (notes[p_id] ||= { "reasons" => {}, "warnings" => [] })["reasons"][s_id.to_s] = [ "手動で変更" ]
    end
    [ from_id, to_id ].each { |p_id| notes[p_id]["warnings"] = [] if notes[p_id] }

    work_day.update!(assignments: assignments, unassigned_staff_ids: unassigned, assignment_notes: notes)

    render json: { status: "success" }
  rescue => e
    Rails.logger.error("Rotation Update Error: #{e.message}")
    render json: { status: "error", message: e.message }, status: :internal_server_error
  end

  private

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
