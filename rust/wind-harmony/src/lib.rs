//! 鸿蒙绑定层最小占位（第 0 步）。
//! 通过 re-export `wind_mobile::MobileCore` 强制 cargo 解析并交叉编译整条主仓核心依赖链。
//! 后续在此实现 C ABI → Node-API → ArkTS 绑定；首版不含同步。

pub use wind_mobile::MobileCore;
