# 「はじめにやること」の表示/非表示と、サンプルデータの出し入れ
class OnboardingController < ApplicationController
  def dismiss
    Current.user.update!(onboarding_dismissed_at: Time.current)
    redirect_back fallback_location: rotation_path,
      notice: "「はじめにやること」を非表示にしました。上の「使い方」のページから、いつでもまた出せます。"
  end

  def reopen
    Current.user.update!(onboarding_dismissed_at: nil)
    redirect_to rotation_path(anchor: "onboarding")
  end

  def load_sample
    if SampleData.load!(Current.work_date)
      redirect_to rotation_path(anchor: "onboarding"),
        notice: "サンプルデータを入れました。#{helpers.work_day_word}と翌日の出勤・必要な配置場所も設定済みです。配置の画面の「配置から時間割まで作る」から試してみてください。"
    else
      redirect_to rotation_path, alert: "配置場所かスタッフが登録済みのため、サンプルデータは入れられません。"
    end
  end

  def clear_sample
    SampleData.clear!
    redirect_to rotation_path(anchor: "onboarding"), notice: "サンプルデータを消しました。自分で登録したデータは残っています。"
  end
end
