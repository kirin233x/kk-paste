import Foundation

extension KeyedDecodingContainer {
    /// 宽松解析：字段缺失或类型不符时返回默认值，保证旧版 / 新版设置文件都能读取。
    public func value<T: Decodable>(_ key: Key, default defaultValue: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? defaultValue
    }
}
