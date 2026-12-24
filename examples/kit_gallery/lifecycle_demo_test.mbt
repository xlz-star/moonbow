///|
/// 和各平台入口一样挂上画廊。
fn mount_gallery(t : @testing.Tester) -> @ui.Entity[@kit_gallery.KitGallery] {
  let gallery = @kit_gallery.kit_gallery_root(t.app(), t.window())
  t.pump()
  t.redraw()
  gallery
}

///|
test "生命周期页：打开自定义协议的链接会切到这一页，网页打开时的地址只记下来" {
  @testing.run(height=1400.0, setup=gallery_setup, t => {
    t.open_link("https://example.com/gallery/")
    mount_gallery(t) |> ignore
    assert_false(t.exists(@testing.by_text("收到的链接")))
    t.open_link("moonbow-gallery://笔记/1")
    t.redraw()
    t.expect_one(@testing.by_text("moonbow-gallery://笔记/1"))
    t.expect_one(@testing.by_text("https://example.com/gallery/"))
    t.set_lifecycle(Inactive)
    t.expect_one(@testing.by_text("不能操作"))
    t.set_lifecycle(Active)
    t.allow_pending()
  })
}

///|
test "生命周期页：被系统回收后再打开，停在原来的页面，章节和草稿都在" {
  @testing.run(height=1400.0, setup=gallery_setup, t => {
    let gallery = mount_gallery(t)
    t.update(gallery, (this, cx) => this.set_page(20, cx))
    t.tap(@testing.by_id("open-chapter"))
    t.tap(@testing.by_id("open-chapter"))
    t.expect_one(@testing.by_text("第 2 章"))
    t.tap(@testing.by_text("写点什么，再让系统回收应用…"))
    t.text_input().commit("没写完的话")
    t.allow_pending()
    let t = t.restart()
    mount_gallery(t) |> ignore
    t.expect_one(@testing.by_text("第 2 章"))
    t.expect_one(@testing.by_text("没写完的话"))
  })
}
