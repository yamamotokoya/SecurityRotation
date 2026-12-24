require "application_system_test_case"
# 一時的: ログインのあと、押した操作が届くかを数える。取り込む前に消す
class TmpProbeTest < ApplicationSystemTestCase
  driven_by :selenium, using: :chrome, screen_size: [ 1280, 900 ] do |o|
    o.add_argument("--no-sandbox")
    o.add_preference("profile.password_manager_leak_detection", false) unless ENV["LEAK_CHECK"] == "on"
  end if ENV["HEADFUL"]

  test "probe" do
    log_in_as users(:one)
    b = page.driver.browser
    wait = ENV["DELAY"].to_f
    sleep wait
    t0 = Time.now
    marks = +""
    n = 0
    state = nil
    while Time.now - t0 < 2.5
      visit(staffs_path) if (n % 8).zero?
      n += 1
      b.execute_script("window.__hit=[]; for(const t of ['pointermove','mousedown','click','blur','focus'])addEventListener(t,e=>{window.__hit.push(t);if(t=='click')e.preventDefault()},true)")
      b.find_element(css: ".site-footer a").click
      sleep 0.05
      ev = b.execute_script("return window.__hit")
      hit = ev.include?("click")
      marks << (hit ? "o" : "x")
      next if hit || state

      state = [ (Time.now - t0).round(2), ev, b.execute_script("return [document.hasFocus(), document.visibilityState, innerWidth, innerHeight]"),
                b.execute_cdp("Target.getTargets")["targetInfos"].map { |t| [ t["type"], t["url"][0, 80] ] } ]
      system("import -window root -resize 900 -quality 45 shot.jpg") if ENV["HEADFUL"]
    end
    File.write("probe.txt", "delay=#{wait} lost=#{marks.count("x")}/#{marks.size} #{marks} #{state.inspect if state}")
  end
end
