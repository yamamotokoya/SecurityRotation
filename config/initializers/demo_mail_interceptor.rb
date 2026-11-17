# 見本(DemoSite の先頭)のログインできる人のアドレス(@demo.invalid)あてのメールは、送る直前に捨てる。
# .invalid は届かない決まりのドメインで、送ると戻ってきて、送り元の評判を下げるため。
# ほかのあて先が残っていれば、そのあて先にだけ送る
class DemoMailInterceptor
  SUFFIX = "@demo.invalid"

  def self.demo_address?(address) = address.to_s.downcase.end_with?(SUFFIX)

  def self.delivering_email(message)
    %i[to cc bcc].each do |field|
      addresses = Array(message.public_send(field))
      next unless addresses.any? { |address| demo_address?(address) }

      message.public_send("#{field}=", addresses.reject { |address| demo_address?(address) })
    end
    message.perform_deliveries = false if [ message.to, message.cc, message.bcc ].all? { |list| Array(list).empty? }
  end
end

ActiveSupport.on_load(:action_mailer) { register_interceptor(DemoMailInterceptor) }
