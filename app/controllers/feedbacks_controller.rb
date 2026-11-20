# 試用のアンケート(決まりは Feedback の先頭)。答える・欄を閉じる。
# 開けるのは、出す相手(Feedback.prompt_for?)の、ログインした管理者だけ。1社1回。
# お試し中に答えたら、試用を延ばす(Organization#extend_trial!)。Stripe の試用の終わりも合わせてずらす
class FeedbacksController < ApplicationController
  before_action :require_prompt

  def new
    @organization = Current.user.organization
    @feedback = Feedback.new
  end

  def create
    @organization = Current.user.organization
    @feedback = build_feedback
    extended = false

    # 会社の行をロックしてから「まだ答えていないか」を確かめる(二度押し・同時に送っても1つだけ・延ばすのは1回)
    saved = @organization.with_lock do
      raise ActiveRecord::Rollback if Feedback.answered?(@organization)

      @feedback.trial_extended = @organization.trial_extendable?
      raise ActiveRecord::Rollback unless @feedback.save

      extended = @feedback.trial_extended? && @organization.extend_trial!
      true
    end

    if saved
      FeedbackMailer.notify_operator(@feedback).deliver_later
      StripeTrialExtensionJob.perform_later(@organization) if extended && @organization.stripe_subscription_id.present?
      redirect_to rotation_path, notice: thanks_message(extended), status: :see_other
    elsif @feedback.errors.any?
      render :new, status: :unprocessable_entity
    else
      redirect_to rotation_path, notice: "ありがとうございます。アンケートは受け取っています。", status: :see_other
    end
  rescue ActiveRecord::RecordNotUnique
    redirect_to rotation_path, notice: "ありがとうございます。アンケートは受け取っています。", status: :see_other
  end

  def dismiss
    Current.user.update!(feedback_dismissed_at: Time.current)
    redirect_back fallback_location: rotation_path, notice: "アンケートの案内を閉じました。もう出しません。"
  end

  private

  def require_prompt
    head :not_found unless Feedback.prompt_for?(Current.user)
  end

  def build_feedback
    submitted = params[:feedback]
    submitted = ActionController::Parameters.new unless submitted.is_a?(ActionController::Parameters)
    answers = Feedback::QUESTIONS.keys.to_h { |key| [ key, submitted[key].to_s.presence ] }
    Feedback.new(
      organization: @organization, user: Current.user, email_address: Current.user.email_address,
      body: submitted[:body].to_s.gsub("\r\n", "\n").strip.presence, # 改行を1字に数える(入力欄の字数と合わせる)
      contact_ok: submitted[:contact_ok] == "1",
      publish_ok: submitted[:publish_ok] == "1",
      plan_status: Feedback.plan_status_of(@organization),
      days_since_signup: @organization.signup_day_number,
      **answers
    )
  end

  def thanks_message(extended)
    return "ありがとうございます。いただいた答えは、作った本人が読みます。" unless extended

    "ありがとうございます。試用を#{helpers.japanese_date_label(@organization.trial_ends_at.to_date)}まで延ばしました。" \
      "いただいた答えは、作った本人が読みます。"
  end

  def allowed_without_site? = true
end
