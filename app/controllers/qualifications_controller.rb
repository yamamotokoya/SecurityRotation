# 資格の一覧・登録・名前変更・削除(1画面で完結させる)
class QualificationsController < ApplicationController
  def index
    @qualifications = Qualification.order(:name)
    @qualification = Qualification.new
    @staff_counts = StaffQualification.group(:qualification_id).count
    @post_counts = PostQualificationRequirement.group(:qualification_id).count
  end

  def create
    @qualification = Qualification.new(qualification_params)
    if @qualification.save
      redirect_to qualifications_path, notice: "資格「#{@qualification.name}」を登録しました。"
    else
      redirect_to qualifications_path, alert: @qualification.errors.full_messages.to_sentence
    end
  end

  def update
    qualification = Qualification.find(params[:id])
    if qualification.update(qualification_params)
      redirect_to qualifications_path, notice: "資格名を「#{qualification.name}」に変更しました。"
    else
      redirect_to qualifications_path, alert: qualification.errors.full_messages.to_sentence
    end
  end

  def destroy
    qualification = Qualification.find(params[:id])
    qualification.destroy
    redirect_to qualifications_path, notice: "資格「#{qualification.name}」を削除しました。"
  end

  private

  def qualification_params
    params.expect(qualification: [ :name ])
  end
end
