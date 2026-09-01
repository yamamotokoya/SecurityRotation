class RotationGroupsController < ApplicationController
  before_action :set_rotation_group, only: %i[show edit update destroy generate_schedule edit_settings update_settings update_time_slot]

  def index
    @rotation_groups = RotationGroup.all
  end

  def show
    @posts = @rotation_group.posts.to_a
    @staffs = @rotation_group.staffs.to_a
    @schedule_slots = @rotation_group.schedule_slots.includes(:staff, :post).order(:start_time)

    # 1日の時間割のコマ（時間帯リスト）を計算
    generator = RotationScheduleGenerator.new(@rotation_group)
    @time_slots = generator.send(:calculate_time_slots).map do |s_time, e_time|
      [s_time.strftime("%H:%M"), e_time.strftime("%H:%M")]
    end

    # 【重要】 group_by にすることで、同じポスト・同じ時間に複数人が入っていても潰れずに全員保持します
    @slot_map = @schedule_slots.group_by { |s| [s.post_id, s.start_time.strftime("%H:%M")] }
    @ng_pairs = NgPair.pluck(:ng_staff_id, :staff_id)
  end

  def new
    @rotation_group = RotationGroup.new
    @posts = Post.all
    @staffs = Staff.all
  end

  def edit
    @posts = Post.all
    @staffs = Staff.all
  end

  def create
    @rotation_group = RotationGroup.new(rotation_group_params)

    if @rotation_group.save
      redirect_to @rotation_group, notice: "グループを作成しました。"
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    if @rotation_group.update(rotation_group_params)
      redirect_to @rotation_group, notice: "グループ情報を更新しました。"
    else
      @posts = Post.all
      @staffs = Staff.all
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @rotation_group.destroy
    redirect_to rotation_groups_url, notice: "グループを削除しました。"
  end

  def generate_schedule
    if params[:rotation_type].present?
      @rotation_group.update!(rotation_type: params[:rotation_type])
    end

    assignments = session[:assignments]
    generator = RotationScheduleGenerator.new(@rotation_group, assignments: assignments)

    if generator.call
      redirect_to @rotation_group, notice: "配置ルールに基づいて1日の時間割を作成しました。"
    else
      redirect_to @rotation_group, alert: "時間割の作成に失敗しました。"
    end
  end

  # 自動配置画面からの一括生成。配置場所を rotation_group_code（無い場合は
  # ポスト単位）ごとにグループ分けし、コードごとに独立した RotationGroup へ
  # それぞれ時間割を作成する。既存の同名グループがあれば、その時間設定
  # （交代時間・始業/終業時刻）は維持したまま中身だけ作り直す。
  def generate_by_code
    results = RotationScheduleGenerator.call_grouped_by_code(assignments: session[:assignments])

    if results.empty?
      redirect_to rotation_path, alert: "配置場所またはスタッフが登録されていないため、時間割を作成できませんでした。"
      return
    end

    failed = results.reject { |r| r[:success] }
    if failed.empty?
      redirect_to rotation_groups_path,
        notice: "配置場所のグループごとに#{results.size}件の時間割を作成しました。グループごとの交代時間・始業/終業時刻は各グループの時間割画面から調整できます。"
    else
      names = failed.map { |r| r[:group]&.name }.compact.join("、")
      redirect_to rotation_groups_path, alert: "一部のグループで時間割の作成に失敗しました: #{names}"
    end
  end

  # 基本設定（1コマの交代時間・始業/終業時刻）だけを編集する簡易画面
  def edit_settings
  end

  def update_settings
    if @rotation_group.update(rotation_group_settings_params)
      notice = case regenerate_schedule
                when true  then "基本設定を更新し、時間割に反映しました。"
                when false then "基本設定は更新しましたが、時間割の再作成に失敗しました。"
                else            "基本設定を更新しました。"
      end

      redirect_to params[:return_to].presence || @rotation_group, notice: notice
    else
      render :edit_settings, status: :unprocessable_entity
    end
  end

  # 時間割の特定のコマ（開始時刻）だけ交代時間を変更する。
  # 例外ルール（RotationGroupTimeRule）として保存し、それ以外の時間帯は
  # 基本の交代時間のまま、以降のコマは自動的に時間がズレて再計算される。
  def update_time_slot
    new_duration = params[:slot_duration_minutes].to_i
    start_time = parse_column_start_time(params[:start_time])

    if start_time.nil? || new_duration <= 0
      redirect_to @rotation_group, alert: "交代時間の指定が正しくありません。"
      return
    end

    existing_rule = @rotation_group.rotation_group_time_rules.detect do |rule|
      rule.start_time.strftime("%H:%M") == start_time.strftime("%H:%M")
    end

    if new_duration == @rotation_group.slot_duration_minutes
      # 基本の交代時間と同じ値に戻した場合は、例外ルールを削除して基本設定に戻す
      # ★ 修正: existing_rule.destroy! だと @rotation_group.rotation_group_time_rules
      # の読み込み済みキャッシュ(このアクション冒頭のdetectで既にロード済み)から
      # 削除済みレコードが取り除かれず、直後のregenerate_scheduleが「もう存在しない
      # はずの例外ルール」を使い続けてしまう(以降のコマの時間がズレて表示が消える
      # 不具合の原因だった)。association経由のdestroyならキャッシュも同期される。
      @rotation_group.rotation_group_time_rules.destroy(existing_rule) if existing_rule
    else
      end_time = start_time + new_duration.minutes
      if existing_rule
        existing_rule.update!(slot_duration_minutes: new_duration, end_time: end_time)
      else
        @rotation_group.rotation_group_time_rules.create!(
          start_time: start_time,
          end_time: end_time,
          slot_duration_minutes: new_duration
        )
      end
    end

    label = "#{start_time.strftime('%H:%M')}〜のコマ"
    case regenerate_schedule
    when false
      redirect_to @rotation_group, alert: "#{label}を#{new_duration}分交代に変更しましたが、時間割の再作成に失敗しました。"
    else
      redirect_to @rotation_group, notice: "#{label}を#{new_duration}分交代に変更し、時間割に反映しました。"
    end
  rescue ActiveRecord::RecordInvalid => e
    redirect_to @rotation_group, alert: "交代時間の変更に失敗しました: #{e.message}"
  end

  private

  # 時間割にすでにコマが作成済みの場合のみ、現在の基本設定・例外ルールで作り直す。
  # 戻り値: 再作成した場合は成功可否(true/false)、そもそも未作成の場合は nil
  def regenerate_schedule
    return nil unless @rotation_group.schedule_slots.exists?

    RotationScheduleGenerator.new(@rotation_group, assignments: session[:assignments]).call
  end

  # 時間割の列ヘッダーに表示されている "HH:MM" 形式の文字列を、
  # 本日の日付を持つ Time（time型カラムとの比較・計算に使えるもの）に変換する
  def parse_column_start_time(str)
    return nil if str.blank?

    match = str.match(/\A(\d{1,2}):(\d{2})\z/)
    return nil unless match

    hour, min = match[1].to_i, match[2].to_i
    return nil unless hour.between?(0, 23) && min.between?(0, 59)

    base_date = Date.today
    Time.zone.local(base_date.year, base_date.month, base_date.day, hour, min)
  end

  def set_rotation_group
    @rotation_group = RotationGroup.find(params[:id])
  end

  def rotation_group_params
    params.require(:rotation_group).permit(
      :name,
      :start_time,
      :end_time,
      :slot_duration_minutes,
      :rotation_type,
      post_ids: [],
      staff_ids: []
    )
  end

  def rotation_group_settings_params
    params.require(:rotation_group).permit(
      :start_time,
      :end_time,
      :slot_duration_minutes
    )
  end
end
