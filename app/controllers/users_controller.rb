# ユーザーの追加・役割と担当現場の変更・削除(会社の管理者だけ)。
# 招待メールはまだ送れないので、管理者が初期パスワードを決めて本人に伝える
class UsersController < ApplicationController
  before_action :require_admin
  before_action :set_user, only: %i[update destroy]

  def create
    unless Current.user.organization.can_add_user?
      return redirect_to organization_path,
        alert: "個人プランでログインできるのは#{Organization::PERSONAL_USER_LIMIT}人です。今のアカウントは今まで通り使えます。",
        flash: { plan_guide: "user" }
    end

    user = Current.user.organization.users.new(user_params)
    if user.save
      redirect_to organization_path, notice: "ユーザー「#{user.email_address}」を追加しました。初期パスワードを本人に伝えてください。"
    else
      redirect_to organization_path, alert: user.errors.full_messages.to_sentence
    end
  end

  def update
    attrs = user_params.except(:email_address)
    attrs = attrs.except(:password) if attrs[:password].blank?
    if @user == Current.user && attrs[:role] == "manager"
      return redirect_to organization_path, alert: "自分を管理者から外すことはできません。"
    end

    if @user.update(attrs)
      redirect_to organization_path, notice: "「#{@user.email_address}」の設定を変更しました。"
    else
      redirect_to organization_path, alert: @user.errors.full_messages.to_sentence
    end
  end

  def destroy
    if @user == Current.user
      return redirect_to organization_path, alert: "自分は削除できません。"
    end

    @user.destroy!
    redirect_to organization_path, notice: "「#{@user.email_address}」を削除しました。", status: :see_other
  end

  private

  def set_user
    @user = Current.user.organization.users.find(params[:id])
  end

  # 担当現場は自分の会社の現場だけ受け付ける
  def user_params
    attrs = params.expect(user: [ :email_address, :password, :role, site_ids: [] ])
    attrs[:site_ids] = Current.user.organization.sites.where(id: attrs[:site_ids]).ids if attrs.key?(:site_ids)
    attrs
  end

  def allowed_without_site? = true
end
