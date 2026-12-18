"""Compile the production launch decision with instrumented state storage."""
from pathlib import Path
import subprocess
import tempfile
import unittest

SRC = Path(__file__).resolve().parents[3] / "src/ps/app/src/App"


class LaunchPolicy(unittest.TestCase):
    def test_policy(self):
        h = (SRC / "Inc/ps_app_runtime.h").read_text(encoding="utf-8")
        s = (SRC / "Src/ps_app_runtime_feature.c").read_text(encoding="utf-8")
        policies = h[h.index("enum {\n    PS_LAUNCH_DEFAULT"):h.index("XStatus PsAppRuntimeFeature_ManageState")]
        code = s[s.index("XStatus PsAppRuntimeFeature_PrepareLaunch("):s.index("void PsAppRuntimeFeature_SaveExit(")]
        harness = r"""
#include <assert.h>
typedef unsigned u32;
typedef int XStatus;
#define PsLog_Event(...) ((void)0)
enum { XST_SUCCESS, XST_FAILURE, XST_INVALID_PARAM };
#define PS_APP_ROM_PATH_MAX_CHARS 128
typedef struct { unsigned state_io_fault, rewind_active; } Feature;
typedef struct { Feature *feature; void *rom; } PsAppRuntimeContext;
static unsigned enabled, valid, reads, meta;
static unsigned PsSettings_AutoResume(void) {return enabled;}
static void PsAppRuntimeFeature_LoadCheckpointMeta(PsAppRuntimeContext *ctx) {
    assert(ctx); ++meta;
}
static int StageChoice(PsAppRuntimeContext *ctx, u32 policy, char *path) {
    assert(ctx && path && policy>=PS_LAUNCH_CHECKPOINT && policy<PS_LAUNCH_LIMIT);
    reads |= 1U<<policy;
    return valid & (1U<<policy) ? XST_SUCCESS : XST_FAILURE;
}
"""
        driver = r"""
int main(void) {
    Feature f={0}; PsAppRuntimeContext ctx={&f,&f};
    const unsigned exit_bit=1U<<PS_LAUNCH_EXIT, rewind_bit=1U<<PS_LAUNCH_CHECKPOINT;
    for (enabled=0;enabled<2;++enabled) for(valid=0;valid<(1U<<PS_LAUNCH_LIMIT);++valid) {
        for(unsigned p=0;p<=PS_LAUNCH_LIMIT;++p) {
            unsigned choice=p; reads=meta=0;
            int rc=PsAppRuntimeFeature_PrepareLaunch(&ctx,&choice);
            if (p==PS_LAUNCH_LIMIT) {assert(rc==XST_INVALID_PARAM && !reads && !meta); continue;}
            assert(meta==1);
            if(p==PS_LAUNCH_DEFAULT || p==PS_LAUNCH_FRESH) {
                unsigned use_exit=p==PS_LAUNCH_DEFAULT && enabled;
                assert(rc==0 && reads==(use_exit ? exit_bit : 0));
                assert(choice==((use_exit && (valid&exit_bit)) ? PS_LAUNCH_EXIT : PS_LAUNCH_FRESH));
            } else if(p==PS_LAUNCH_CONTINUE) {
                assert((rc==0)==!!(valid&(exit_bit|rewind_bit)));
                assert(choice==((valid&exit_bit)?PS_LAUNCH_EXIT:PS_LAUNCH_CHECKPOINT));
                assert(reads==((valid&exit_bit)?exit_bit:(exit_bit|rewind_bit)));
            } else {
                assert(reads==(1U<<p) && choice==p);
                assert((rc==0)==!!(valid&reads));
            }
        }
    }
    f.state_io_fault=1;
    for(unsigned p=0;p<PS_LAUNCH_LIMIT;++p) {
        unsigned choice=p; reads=0;
        int rc=PsAppRuntimeFeature_PrepareLaunch(&ctx,&choice);
        assert(!reads && ((rc==0)==(p<=PS_LAUNCH_FRESH)));
    }
}
"""
        with tempfile.TemporaryDirectory() as work:
            f=Path(work)/"test.c"
            f.write_text(policies+harness+code+driver,encoding="utf-8")
            subprocess.run(["gcc","-Wall","-Wextra","-Werror","-std=c11",str(f),"-o",str(f.with_suffix(""))],check=True)
            subprocess.run([str(f.with_suffix(""))],check=True,timeout=10)
