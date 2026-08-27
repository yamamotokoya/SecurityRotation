class RotationGroupsController < ApplicationController
  before_action :set_rotation_group, only: %i[show edit update destroy generate_schedule edit_settings update_settings]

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

  # 基本設定（1コマの交代時間・始業/終業時刻）だけを編集する簡易画面
  def edit_settings
  end

  def update_settings
    if @rotation_group.update(rotation_group_settings_params)
      notice = "基本設定を更新しました。"

      # すでに時間割が作成済みの場合は、新しい交代時間・開始/終了時刻で作り直して表示に反映する
      if @rotation_group.schedule_slots.exists?
        generator = RotationScheduleGenerator.new(@rotation_group, assignments: session[:assignments])
        notice = generator.call ? "基本設定を更新し、時間割に反映しました。" : "基本設定は更新しましたが、時間割の再作成に失敗しました。"
      end

      redirect_to params[:return_to].presence || @rotation_group, notice: notice
    else
      render :edit_settings, status: :unprocessable_entity
    end
  end

  private

  def set_rotation_group
    @rotation_group = RotationGroup.find(params[:id])
  end

  def rotation_group_params
    params.require(:rotation_group).permit(
      :name,
      :start_time,
      :end_time,
      :slot_duration_minutes,
      :rotation_type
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
