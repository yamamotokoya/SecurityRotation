module Authentication
  extend ActiveSupport::Concern

  # 試用のあとに使えなくなったアカウント(お試し中に足したログインできる人。Organization の先頭)への案内
  PLAN_LOCKED_MESSAGE = "このアカウントは、会社の試用が終わったため、今はログインできません。" \
                        "会社の管理者が法人プランにすると、また使えます（データは残っています）。".freeze

  included do
    before_action :require_authentication
    helper_method :authenticated?
  end

  class_methods do
    def allow_unauthenticated_access(**options)
      skip_before_action :require_authentication, **options
    end
  end

  private
    def authenticated?
      resume_session
    end

    def require_authentication
      resume_session || request_authentication
    end

    def resume_session
      Current.session ||= find_session_by_cookie
    end

    # 見本(DemoSite の先頭)の期限を過ぎたログインは使わない。ログインの記録と cookie を消し、
    # 紹介ページへ戻す(request_authentication)。見本の会社そのものは DestroyExpiredDemosJob が消す
    def find_session_by_cookie
      return unless cookies.signed[:session_id]

      found = Session.includes(user: :organization).find_by(id: cookies.signed[:session_id])
      return found if found.nil?

      if found.user.organization.demo_expired?
        @demo_expired = true
      elsif !found.user.login_allowed?
        # 試用が終わり、使えなくなったアカウント(Organization の先頭)。ログインしたままでも次に開いたときに外す
        @plan_locked = true
      else
        return found
      end

      found.destroy
      cookies.delete(:session_id)
      nil
    end

    def request_authentication
      if @demo_expired
        flash[:demo_notice] = "見本の時間（#{Organization::DEMO_HOURS}時間）が終わりました。入れた内容は消えます。もう一度触るときは、下のボタンから始めてください。"
        return redirect_to landing_path
      end
      return redirect_to new_session_path, alert: PLAN_LOCKED_MESSAGE if @plan_locked

      session[:return_to_after_authenticating] = request.url
      redirect_to new_session_path
    end

    def after_authentication_url
      session.delete(:return_to_after_authenticating) || root_url
    end

    # ログイン・申し込み・ログアウトでは、前の人が選んでいた日付を持ち越さない(今日から始める)
    def start_new_session_for(user)
      clear_work_date!
      user.sessions.create!(user_agent: request.user_agent, ip_address: request.remote_ip).tap do |session|
        Current.session = session
        cookies.signed.permanent[:session_id] = { value: session.id, httponly: true, same_site: :lax }
      end
    end

    # 見本のログイン。cookie は見本が消える時刻で切れる(ずっと残るログインにしない)
    def start_demo_session_for(user)
      clear_work_date!
      user.sessions.create!(user_agent: request.user_agent, ip_address: request.remote_ip).tap do |session|
        Current.session = session
        cookies.signed[:session_id] = { value: session.id, httponly: true, same_site: :lax,
                                        expires: user.organization.demo_expires_at }
      end
    end

    def terminate_session
      clear_work_date!
      Current.session.destroy
      cookies.delete(:session_id)
    end
end
