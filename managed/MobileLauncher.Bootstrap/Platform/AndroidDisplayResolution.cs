namespace MobileLauncher.Bootstrap.Platform;

public static class AndroidDisplayResolution
{
    public const int MinScalePercent = 50;
    public const int MaxScalePercent = 100;
    public const int ScaleStepPercent = 5;
    public const int QhdPlusMinDimension = 1400;
    public const int QhdPlusDefaultPercent = 80;

    public static bool IsValidScalePercent(int percent) =>
        percent is >= MinScalePercent and <= MaxScalePercent && percent % ScaleStepPercent == 0;

    public static int RecommendPercentForDisplay(int width, int height)
    {
        var (_, landscapeHeight) = NormalizeLandscape(width, height);
        return landscapeHeight >= QhdPlusMinDimension ? QhdPlusDefaultPercent : MaxScalePercent;
    }

    public static (int Width, int Height) NormalizeLandscape(int width, int height)
    {
        if (width <= 0 || height <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(width), "Android display dimensions must be positive.");
        }

        return width >= height ? (width, height) : (height, width);
    }

    // SDL owns the drawable. Only size the game's render target here.
    internal static (int Width, int Height) ScaleIos(int width, int height, int percent, int minWidth, int minHeight)
    {
        var (w, h) = Scale(width, height, percent, minWidth, minHeight);
        if (w == width && h == height) return (w, h);
        static int Even(int pixels, int minimum, int maximum) =>
            pixels % 2 == 0 ? pixels : pixels > minimum ? pixels - 1 : Math.Min(maximum, pixels + 1);
        return (Even(w, minWidth, width), Even(h, minHeight, height));
    }

    public static (int Width, int Height) Scale(int width, int height, int percent, int minWidth, int minHeight)
    {
        if (width <= 0 || height <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(width), "Android display dimensions must be positive.");
        }

        if (!IsValidScalePercent(percent) || percent == MaxScalePercent)
        {
            return (width, height);
        }

        int clampedMinWidth = Math.Max(0, minWidth);
        int clampedMinHeight = Math.Max(0, minHeight);
        double minimumScale = Math.Max((double)clampedMinWidth / width, (double)clampedMinHeight / height);
        double scale = Math.Min(1.0, Math.Max(percent / 100.0, minimumScale));
        return ((int)Math.Ceiling(width * scale), (int)Math.Ceiling(height * scale));
    }
}
