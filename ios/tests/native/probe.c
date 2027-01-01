#include <SDL3/SDL.h>
#include <mojoshader.h>
#include <stdio.h>
#include <string.h>

void TML_SDL_SendKey(int code, int down);
void TML_SDL_SendMouseButton(int button, int down);
void TML_SDL_MovePointerNormalized(float x, float y);

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "%s failed: %s\n", #expr, SDL_GetError()); return 1; } } while (0)

int main(void)
{
    CHECK(SDL_Init(SDL_INIT_VIDEO | SDL_INIT_AUDIO));
    SDL_Window *window = SDL_CreateWindow("probe", 320, 180, 0);
    CHECK(window);
    SDL_AudioDeviceID audio = SDL_OpenAudioDevice(SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, NULL);
    CHECK(audio);
    TML_SDL_SendKey(SDL_SCANCODE_SPACE, 1);
    CHECK(SDL_GetKeyboardState(NULL)[SDL_SCANCODE_SPACE]);
    TML_SDL_SendKey(SDL_SCANCODE_SPACE, 0);
    CHECK(!SDL_GetKeyboardState(NULL)[SDL_SCANCODE_SPACE]);
    TML_SDL_MovePointerNormalized(0.5f, 0.5f);
    float x, y;
    TML_SDL_SendMouseButton(SDL_BUTTON_LEFT, 1);
    CHECK(SDL_GetMouseState(&x, &y) & SDL_BUTTON_LMASK);
    CHECK(x == 160 && y == 90);
    TML_SDL_SendMouseButton(SDL_BUTTON_LEFT, 0);
    CHECK(!(SDL_GetMouseState(NULL, NULL) & SDL_BUTTON_LMASK));
    puts("PASS SDL audio open, key, pointer and mouse button press/release");

    // ps_2_0: mov oC0, c0
    const Uint32 shader[] = {0xffff0200, 0x02000001, 0x800f0800, 0xa0e40000, 0x0000ffff};
    for (int valid = 0; valid <= 1; valid++) {
        const MOJOSHADER_parseData *result = MOJOSHADER_parse("metal", "probe",
            (const unsigned char *)shader, valid ? sizeof(shader) : 8,
            NULL, 0, NULL, 0, NULL, NULL, NULL);
        if (valid) {
            if (result->error_count) fprintf(stderr, "%s\n", result->errors[0].error);
            CHECK(!result->error_count && result->output && strstr(result->output, "fragment"));
            printf("PASS ps_2_0 -> %d bytes MSL\n", result->output_len);
        } else {
            CHECK(result->error_count > 0);
            puts("PASS truncated shader rejected");
        }
        MOJOSHADER_freeParseData(result);
    }
    SDL_CloseAudioDevice(audio);
    SDL_DestroyWindow(window);
    SDL_Quit();
    return 0;
}
