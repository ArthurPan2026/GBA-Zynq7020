#include "Ui/Inc/ps_ui_library.h"
#include <assert.h>
#include <stdio.h>

static void check(const char *raw, unsigned mbits, const char *want) {
    size_t n = PsUi_TitleBytes(raw, mbits * 131072U);
    assert(n == strlen(want) && !memcmp(raw, want, n));
}

int main(void) {
    check("耀西岛[Flyeyes](简)(US)(40Mb)", 40, "耀西岛[Flyeyes]");
    check("游戏 (Rev 2) (JP)(128Mb)", 128, "游戏 (Rev 2)");
    check("Demo (US)", 8, "Demo (US)");
    check("Demo (40Mb)", 40, "Demo (40Mb)");
    check("Demo (US)(40Mb)", 32, "Demo (US)(40Mb)");
    check("Demo (US)(40MB)", 40, "Demo (US)(40MB)");
    check("Demo (XX)(40Mb)", 40, "Demo (XX)(40Mb)");
    check("Demo (US)(40Mb) [hack]", 40, "Demo (US)(40Mb) [hack]");
    check("(US)(40Mb)", 40, "(US)(40Mb)");
    check("  (简)(JP)(40Mb)", 40, "  (简)(JP)(40Mb)");
    check("A.B.游戏[中文](v1.2)(繁)(UE)(64Mb)", 64, "A.B.游戏[中文](v1.2)");
    check("A（简）（US）（40Mb）", 40, "A（简）（US）（40Mb）");
    check("测试", 0, "测试");
    check("", 0, "");
    assert(PsUi_TitleConflict("Demo(US)(8Mb)", 4, "demo(JP)(8Mb)", 4));
    assert(PsUi_TitleConflict("Demo", 4, "Demo(US)(8Mb)", 4));
    assert(PsUi_TitleConflict("Demo(US)(8Mb)", 4, "Demo", 4));
    assert(!PsUi_TitleConflict("Demo A(US)(8Mb)", 6, "Demo B(US)(8Mb)", 6));
    assert(!PsUi_TitleConflict("红(US)(8Mb)", 3, "蓝(US)(8Mb)", 3));
    unsigned heights[] = {480, 720, 1080};
    unsigned available[] = {194, 291, 435};
    for (unsigned i = 0; i < 3; ++i) {
        PsUiListLayout l = PsUi_ListLayout(heights[i]);
        assert(l.rows == 6 + (int)i);
        assert((unsigned)(l.rows*l.row_height + (l.rows-1)*l.gap) <= available[i]);
    }
    puts("UI_LIBRARY_PASS");
    return 0;
}
