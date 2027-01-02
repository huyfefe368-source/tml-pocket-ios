"""Exercise the pinned patch in a scratch tree; this is not an iOS GPU test."""
import hashlib
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

src, patch, cmake, cc = sys.argv[1:]
metal = Path("src/gpu/metal/SDL_gpu_metal.m")
uikit = Path("src/video/uikit/SDL_uikitviewcontroller.m")
events = Path("src/video/uikit/SDL_uikitevents.m")

with tempfile.TemporaryDirectory(prefix="tml-sdl-ios-") as tmp:
    root = Path(tmp)
    for f in (metal, uikit, events):
        (root / f).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(Path(src) / f, root / f)

    def run(*args):
        subprocess.run(args, cwd=root, check=True)

    def hashes():
        return [hashlib.sha256((root / f).read_bytes()).digest() for f in (metal, uikit, events)]

    run(cmake, "-P", patch)
    first = hashes()
    run(cmake, "-P", patch)
    run(cmake, "-DTML_IOS_CHECK_ONLY=ON", "-P", patch)
    assert hashes() == first, "Patching on each configure must be idempotent"

    assert (root / events).read_text().count("CFAbsoluteTimeGetCurrent() < tmlPumpDeadline") == 2
    source = (root / metal).read_text()
    acquire = source.split("static bool METAL_INTERNAL_AcquireSwapchainTexture(", 1)[1]
    pre, acquire = acquire.split("windowData->drawable = [windowData->layer nextDrawable];", 1)
    guard, rest = acquire.split("windowData->texture.handle = [windowData->drawable texture];", 1)
    assert "*texture = NULL;" in pre and "windowDataCount += 1" not in pre
    assert rest.index("windowDataCount += 1") < rest.index("*texture = (SDL_GPUTexture *)")
    # Compile the actual inserted nil branch, replacing only Metal inputs. Assert
    # that a missing drawable is not enqueued and that the following valid frame
    # can take the normal path (including after a previously non-null handle).
    case = r"""
#include <stdbool.h>
#include <stddef.h>
#include <assert.h>
#define nil NULL
typedef struct { void *drawable; struct { void *handle; } texture; } Win;
static bool get(Win *windowData, void *drawable, void **texture,
                unsigned *swapchainTextureWidth, unsigned *swapchainTextureHeight,
                unsigned *enqueued) {
    *texture = NULL; windowData->drawable = drawable;
""" + guard + r"""
    windowData->texture.handle = drawable; *texture = drawable; ++*enqueued; return true;
}
int main(void) {
    unsigned n=0, w=30, h=20; Win win={0}; void *out=NULL;
    assert(get(&win,&win,&out,&w,&h,&n) && n==1 && out==&win);
    assert(get(&win,NULL,&out,&w,&h,&n) && n==1 && !out && !win.texture.handle && !w && !h);
    assert(get(&win,NULL,&out,NULL,NULL,&n) && n==1 && !out);
    assert(get(&win,&win,&out,NULL,NULL,&n) && n==2 && out==&win);
}
"""
    (root / "case.c").write_text(case)
    run(cc, "-std=c99", "-Wall", "-Werror", "case.c", "-o", "case")
    run(str(root / "case"))
