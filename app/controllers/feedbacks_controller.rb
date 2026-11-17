# 「ローテポンを使ってみて、どうですか」の一言を受け取る・欄を閉じる(決まりは Feedback の先頭)。
# 送れるのは、欄を出す相手(Feedback.prompt_for?)の、ログインした管理者だけ。1人1回
class FeedbacksController < ApplicationController
  before_action :require_prompt

  def create
    organization = Current.user.organization
    feedback = Feedback.new(
      organization:, user: Current.user, email_address: Current.user.email_address,
      body: params.dig(:feedback, :body).to_s.gsub("\r\n", "\n").strip, # 改行を1字に数える(入力欄の字数と合わせる)
      contact_ok: params.dig(:feedback, :contact_ok) == "1",
      plan_status: Feedback.plan_status_of(organization),
      days_since_signup: Feedback.signup_day_number(organization)
    )

    if feedback.save
      FeedbackMailer.notify_operator(feedback).deliver_later
      redirect_back fallback_location: rotation_path, notice: "ありがとうございます。いただいた一言は、作った本人が読みます。"
    else
      message = feedback.errors.of_kind?(:body, :too_long) ? "一言は#{Feedback::BODY_MAX}字までで書いてください。" : "一言を書いてから送ってください。"
      redirect_back fallback_location: rotation_path, alert: message
    end
  rescue ActiveRecord::RecordNotUnique
    redirect_back fallback_location: rotation_path, notice: "ありがとうございます。一言は受け取っています。"
  end

  def dismiss
    Current.user.update!(feedback_dismissed_at: Time.current)
    redirect_back fallback_location: rotation_path, notice: "「使ってみてどうですか」の欄を閉じました。もう出しません。"
  end

  private

  def require_prompt
    head :not_found unless Feedback.prompt_for?(Current.user)
  end

  def allowed_without_site? = true
end
