# 会社の設定(会社の管理者だけ)。会社名・現場・ユーザー・会社の名簿をまとめて管理する
class OrganizationsController < ApplicationController
  before_action :require_admin

  def show
    @organization = Current.user.organization
    @sites = @organization.sites.order(:id)
    @users = @organization.users.includes(:sites).order(:id)
    @roster = Staff.unscoped.where(organization: @organization).includes(:sites).order(:name)
    @new_user = User.new(role: "manager")
  end

  def update
    organization = Current.user.organization
    if organization.update(params.expect(organization: [ :name ]))
      redirect_to organization_path, notice: "会社名を変更しました。"
    else
      redirect_to organization_path, alert: organization.errors.full_messages.to_sentence
    end
  end

  private

  def allowed_without_site? = true
end
