@Entry
@Component
struct Index {
  build() {
    Row() {
      Column() {
        Text('小鹤清风 · 鸿蒙版')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
        Text('手机 / 平板骨架 · 首版不含同步')
          .fontSize(14)
          .margin({ top: 8 })
      }
      .width('100%')
    }
    .height('100%')
  }
}
