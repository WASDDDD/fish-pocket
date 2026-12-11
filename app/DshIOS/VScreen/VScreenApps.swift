import Foundation

/// The names people say, turned into the place on the web that stands for them.
///
/// The virtual screen cannot run a native app (iOS gives an app no second display), so "open 小红书"
/// means its website: the mobile site, in a screen the size of a phone, is the closest thing to the
/// app that an iPhone can honestly offer. A name not in this table becomes a search.
enum VScreenApps {
    /// Name → address. Both the Chinese name and the one people type are keys.
    static let table: [String: String] = [
        "小红书": "https://www.xiaohongshu.com",
        "xiaohongshu": "https://www.xiaohongshu.com",
        "rednote": "https://www.xiaohongshu.com",
        "微博": "https://m.weibo.cn",
        "weibo": "https://m.weibo.cn",
        "知乎": "https://www.zhihu.com",
        "zhihu": "https://www.zhihu.com",
        "豆瓣": "https://m.douban.com",
        "douban": "https://m.douban.com",
        "抖音": "https://www.douyin.com",
        "douyin": "https://www.douyin.com",
        "tiktok": "https://www.tiktok.com",
        "b站": "https://m.bilibili.com",
        "哔哩哔哩": "https://m.bilibili.com",
        "bilibili": "https://m.bilibili.com",
        "淘宝": "https://main.m.taobao.com",
        "taobao": "https://main.m.taobao.com",
        "京东": "https://m.jd.com",
        "jd": "https://m.jd.com",
        "拼多多": "https://mobile.yangkeduo.com",
        "pinduoduo": "https://mobile.yangkeduo.com",
        "大众点评": "https://m.dianping.com",
        "dianping": "https://m.dianping.com",
        "美团": "https://i.meituan.com",
        "meituan": "https://i.meituan.com",
        "高德地图": "https://m.amap.com",
        "amap": "https://m.amap.com",
        "百度地图": "https://map.baidu.com",
        "baidumap": "https://map.baidu.com",
        "网易云音乐": "https://music.163.com",
        "netease": "https://music.163.com",
        "qq音乐": "https://y.qq.com",
        "qqmusic": "https://y.qq.com",
        "贴吧": "https://tieba.baidu.com",
        "tieba": "https://tieba.baidu.com",
        "百度": "https://m.baidu.com",
        "baidu": "https://m.baidu.com",
        "bing": "https://cn.bing.com",
        "google": "https://www.google.com",
        "github": "https://github.com",
        "gmail": "https://mail.google.com",
        "youtube": "https://m.youtube.com",
        "x": "https://x.com",
        "twitter": "https://x.com",
        "reddit": "https://www.reddit.com",
        "instagram": "https://www.instagram.com",
        "whatsapp": "https://web.whatsapp.com",
        "telegram": "https://web.telegram.org",
        "wikipedia": "https://zh.m.wikipedia.org",
        "维基百科": "https://zh.m.wikipedia.org",
    ]

    /// The address for a name, if the name is one we know. Case and spaces do not matter.
    static func address(_ name: String) -> URL? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let address = table[key] else { return nil }
        return URL(string: address)
    }
}
