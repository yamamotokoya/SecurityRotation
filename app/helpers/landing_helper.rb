# 紹介ページ(LP)の画面で使う。
module LandingHelper
  # LP に付いて来た utm_source(例: 共有リンクからの share)を、申し込みのボタンの先へ引き継ぐための値。
  # 数字の画面で、その経路から来た人が申し込みの画面まで進んだかを分けて見るため(DailyPageVisit の先頭)。
  # 英数字と . _ - の40字までだけを通し、それ以外・無いときは nil(リンクに何も付けない)
  def carried_utm_source
    value = DailyPageVisit.utm_source_of(params[:utm_source])
    value.presence unless value == DailyPageVisit::OTHER
  end
end
