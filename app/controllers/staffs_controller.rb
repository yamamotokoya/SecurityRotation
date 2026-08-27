class StaffsController < ApplicationController
  before_action :set_staff, only: %i[ show edit update destroy ]

  # GET /staffs or /staffs.json
  def index
    @staffs = Staff.all
  end

  # GET /staffs/1 or /staffs/1.json
  def show
  end

  # GET /staffs/new
  def new
    @staff = Staff.new
  end

  # GET /staffs/1/edit
  def edit
  end

  # POST /staffs or /staffs.json
  def create
    @staff = Staff.new(staff_params)

    respond_to do |format|
      if @staff.save
        format.html { redirect_to @staff, notice: "Staff was successfully created." }
        format.json { render :show, status: :created, location: @staff }
      else
        format.html { render :new, status: :unprocessable_content }
        format.json { render json: @staff.errors, status: :unprocessable_content }
      end
    end
  end

  # PATCH/PUT /staffs/1 or /staffs/1.json
  def update
    respond_to do |format|
      if @staff.update(staff_params)
        format.html { redirect_to @staff, notice: "Staff was successfully updated.", status: :see_other }
        format.json { render :show, status: :ok, location: @staff }
      else
        format.html { render :edit, status: :unprocessable_content }
        format.json { render json: @staff.errors, status: :unprocessable_content }
      end
    end
  end

  # DELETE /staffs/1 or /staffs/1.json
  def destroy
    @staff.destroy!

    respond_to do |format|
      format.html { redirect_to staffs_path, notice: "Staff was successfully destroyed.", status: :see_other }
      format.json { head :no_content }
    end
  end

  def import
    if params[:file].present?
      count = Staff.import(params[:file])
      if count > 0
        redirect_to staffs_path, notice: "🎉 #{count}件の派遣名簿（CSV）を取り込み、出勤履歴を更新しました！"
      else
        redirect_to staffs_path, alert: "⚠️ CSVから有効なデータが検出されませんでした。1行目の見出しが「社員番号」「氏名」「支社名」になっているか確認してください。"
      end
    else
      redirect_to staffs_path, alert: "⚠️ CSVファイルを選択してください。"
    end
  rescue StandardError => e
    redirect_to staffs_path, alert: "❌ 取り込みエラーが発生しました: #{e.message}"
  end

  # ★ 追加：本日の出勤/休み切り替えアクション
  def toggle_attendance
    @staff = Staff.find(params[:id])
    today_work = @staff.work_histories.find_by(work_date: Date.today)

    if today_work
      today_work.destroy
      flash_msg = "「#{@staff.name}」さんを本日の『休み』に変更しました。"
    else
      @staff.work_histories.create!(work_date: Date.today)
      flash_msg = "「#{@staff.name}」さんを本日の『出勤』に変更しました！"
    end

    # 元のページ（スタッフ一覧画面）に戻る
    redirect_back fallback_location: staffs_path, notice: flash_msg
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_staff
      @staff = Staff.find(params.expect(:id))
    end

    # Only allow a list of trusted parameters through.
    def staff_params
      params.expect(staff: [ :employee_number, :name, :staff_type, :branch_name, :score_adjustment, :notes ])
    end
end
