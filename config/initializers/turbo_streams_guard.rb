# Turbo の既定の受け口(Turbo::StreamsChannel)は、署名つきの名前さえあれば、権限を確かめずに受け付ける。
# トラブル報告の配り先(名前が「trouble:」で始まる)は、権限を確かめる TroubleReportsChannel からだけ
# 受け取れるようにし、既定の受け口では断る(TroubleReport の先頭)。
module TurboStreamsGuard
  PROTECTED_PREFIX = "trouble:"

  def subscribed
    stream_name = verified_stream_name_from_params
    return reject if stream_name&.start_with?(PROTECTED_PREFIX)

    super
  end
end

Rails.application.config.to_prepare do
  Turbo::StreamsChannel.prepend(TurboStreamsGuard) unless Turbo::StreamsChannel <= TurboStreamsGuard
end
