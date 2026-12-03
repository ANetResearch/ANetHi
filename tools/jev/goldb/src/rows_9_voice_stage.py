# Context pass: voice flags and busy-stage contexts on rows that stay self-contained,
# plus five extra media rows (and their five drops) to reach the media share.
# --- voice (text already reads like a transcript: no punctuation, fillers)
for _m, _t in [
 ("note","老王新号码 138 0013 8822"),("note","Aria说 deadline可以延到下周"),("note","和Anna吃饭 她推荐了那家 omakase 叫 Sushi Kou"),
 ("note","客户更在意交付时间 不是价格"),("note","out of milk again"),
 ("remind","明早八点提醒我交报告"),("remind","给妈打个电话"),("remind","下周一前把发票发给财务"),("remind","明天9点面试 提醒我提前半小时出门"),
 ("remind","pick up dry cleaning thurs"),("remind","remind me to send the invoice to Dana tomorrow morning"),
 ("recall","上个月电费多少"),("recall","老王的号码是多少"),("recall","where did I park"),("recall","what's Dana's number"),
 ("recall","我上次停车在哪"),("recall","what did Anna say about the contract"),
 ("chat","你好"),("chat","今天好累"),("chat","how long to boil an egg"),("chat","溏心蛋煮几分钟"),("chat","thinking about whether to take the job"),
 ("chat","有点想辞职"),("chat","HPKE 是什么"),
 ("task","帮我把这周的笔记整理成周报"),("task","帮我订三月去东京的机票"),("task","draft a reply to Anna"),("task","can you book flights for March"),("task","帮我给 Aria 起草个回复 说周四可以"),
 ("app","切换到中文"),("app","open approvals"),("app","撤销"),("app","undo"),("app","搜索 停车"),("app","open settings"),
]:
    O(_m, _t, v="voice")
# --- busy stage, self-contained messages (spec 12.1 G1: own verb + object keeps its own mode)
for _m, _t, _st, _sa in [
 ("note","嗯 那个 今天开会 老板说下个季度预算砍百分之十五","answer","min"),("note","张姐说他们小区物业电话是 0571 8812 3345","chat","hour"),
 ("note","今天路上想到 能不能把周报里的数字自动抓出来 记一下","task_done","now"),("note","那个 小满生日是三月九号 记一下","note","min"),
 ("note","idea: a podcast about tea","note","now"),("note","mia's kid is Leo, 6, loves dinosaurs","answer","hour"),
 ("note","so um dentist said no coffee after the procedure for like 24 hrs","chat","min"),("note","standup notes: auth bug 修好了 waiting on QA","task_running","hour"),
 ("remind","嗯 明天 要带身份证去办银行卡","note","min"),("remind","交房租","chat","hour"),("remind","下周一前把发票发给财务","task_done","min"),
 ("remind","remind me to send the invoice to Dana tomorrow morning","task_done","hour"),("remind","don't forget: passport renewal before March","chat","now"),
 ("remind","pick up dry cleaning thurs","note","hour"),("remind","明天 standup 前把 PR review 完","task_running","min"),("remind","今晚 deploy 之前 check 一下 migration","task_running","now"),
 ("remind","回复房东","chat","hour"),("remind","拿干洗","answer","min"),("remind","dont forget keys","chat","hour"),
 ("recall","我的待办有哪些","answer","hour"),("recall","我和Aria约了什么时候","note","now"),("recall","我的笔记里有提到 Kubernetes 吗","chat","min"),
 ("recall","what are my todos","answer","hour"),("recall","when did I last note something about the dentist","chat","min"),("recall","what did Leah ask me last friday","task_done","hour"),
 ("recall","any notes about the lease?","note","min"),("recall","上周 standup 我讲了什么","answer","min"),("recall","我周三有没有会","chat","hour"),
 ("recall","how many runs did I log this month","answer","hour"),("recall","最近三条语音笔记说了啥","chat","min"),("recall","上次开会的结论是什么","task_done","hour"),
 ("chat","HPKE 是什么","task_done","hour"),("chat","这个热量高吗","answer","hour"),("chat","how long to boil an egg","chat","hour"),
 ("chat","so um should I reply to him tonight or wait until morning","note","hour"),("chat","帮我 explain 一下 HPKE 是啥","answer","hour"),
 ("chat","feeling 有点 burnout","chat","hour"),("chat","你觉得我该不该 learn Swift","answer","hour"),("chat","how do you say 辛苦了 in English","answer","min"),
 ("chat","那个 你说 为什么周一总是特别难熬","note","hour"),("chat","今天 meeting 太多了 好累","task_done","min"),
 ("task","总结这段文字：本季度用户增长放缓，主要原因是获客成本上升，渠道效率下降，同时老用户留存略有改善。","answer","hour"),
 ("task","find me the cheapest hotel near the venue for March 12","task_running","min"),("task","check my laptop for what's eating disk space","task_done","hour"),
 ("task","把 main 分支合并到 release 然后打 tag","task_done","now"),("task","帮我起草一份请假申请 下周二到周四","answer","hour"),
 ("task","帮我把本周花销汇总一下 做个表","note","min"),("task","帮我 book 一个周六晚上的 table for 4","answer","min"),
 ("task","帮我 draft 一封给 Kevin 的 follow-up email","chat","hour"),("task","在我的 laptop 上 run 一下 migration","approval","min"),
 ("task","帮我在 Notion 里建个 roadmap 页面","task_running","now"),
 ("app","打开设置","answer","now"),("app","切换成英文","chat","min"),("app","open memory","task_running","min"),("app","go to calendar","approval","now"),
 ("app","看日历","task_done","now"),("app","settings","answer","now"),
]:
    O(_m, _t, st=_st, sa=_sa)
# --- five extra media rows, five drops
R("chat", "这个药能和咖啡一起吃吗", v="share", att=["image"], sc=["product"], ocr="布洛芬缓释胶囊 0.3g*20粒 每次1粒 每日2次", lg="zh")
R("note", "stored in bay 4, top shelf", v="share", att=["image"], sc=["other"], lg="en")
R("task", "把这张表格里的数字抄成Excel", wh="computer", ag="both", v="share", att=["image"], sc=["document"], ocr="Q3 收入 120万 成本 85万 利润 35万", lg="zh")
R("recall", "我之前存过这个 link 吗", v="share", att=["link"], lk="github.com · anthropics/claude-code", lg="mixed")
R("remind", "renew before it expires", v="share", att=["screenshot"], ocr="Your domain anetsite.example expires on 2027-01-04. Auto-renew is off.", sc=["other"], lg="en")
D("chat", "怎么用 Excel 的 vlookup")
D("note", "idea: a podcast about tea")
D("task", "turn these bullets into a polished email: shipped v2 / two bugs open / need review by thu / demo fri 10am")
D("recall", "我有没有记过小满的生日")
D("remind", "明天交 timesheet")
for _m, _t, _st, _sa in [
 ("remind","给小满买生日蛋糕 周六取","answer","hour"),("remind","周四之前把报销单交了","task_done","hour"),("remind","下班路上买菜 鸡蛋 青菜 豆腐","chat","hour"),
 ("remind","周一 follow up 一下 Kevin 的 offer","answer","min"),("recall","这周我都做了什么","answer","hour"),("app","打开记忆","answer","hour"),("app","打开洞察","chat","min"),
]:
    O(_m, _t, st=_st, sa=_sa)
