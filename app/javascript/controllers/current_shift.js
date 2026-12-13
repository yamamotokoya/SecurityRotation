// 勤務を分けた現場で、今見ている勤務の ID(レイアウトの <meta name="site-shift">。勤務のタブで選んだもの)。
// 名札のドラッグなど、勤務ごとの配置に書く送信に shift として付ける。別のタブで勤務を切り替えたあとでも、
// この画面の勤務に書く(サーバーは params[:shift] をセッションより先に見る。ShiftScoped)。分けていない現場では何も付けない
export function withShift(body) {
  const id = document.querySelector('meta[name="site-shift"]')?.content
  return id ? { ...body, shift: id } : body
}
