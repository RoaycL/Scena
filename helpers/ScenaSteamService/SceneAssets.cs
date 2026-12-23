using SteamKit2;

// Shared shaders and materials that scene wallpapers refer to. They belong to Wallpaper Engine, so they
// are fetched with the user's own account (which must own it) and never shipped with Scena.
// Only files under assets/ of the Windows content depot are downloaded; no program files.
internal static partial class Program
{
    private const uint SceneAssetsDepotId = 431961;
    private const string SceneAssetsItem = "scene-assets";

    private static async Task DownloadSceneAssets(Request request, CancellationToken cancellation)
    {
        ValidateStoredCredential(request);
        var contentRoot = ValidatedDirectory(request.ContentRoot);
        var staging = Path.Combine(ValidatedDirectory(request.StagingRoot), SceneAssetsItem);
        Directory.CreateDirectory(staging);

        await using var session = new Session(cancellation);
        Emit(new { v = 1, id = request.Id, type = "connecting" });
        await session.ConnectAsync(cancellation);
        Emit(new { v = 1, id = request.Id, type = "authorizing" });
        await session.LogOnAsync(request.AccountName!, request.RefreshToken!, request.LoginId, cancellation);

        var manifestId = await PublicManifest(session.Client, cancellation);
        var (key, servers) = await PrepareDepot(session.Client, cancellation, SceneAssetsDepotId);
        using var cdn = new SteamKit2.CDN.Client(session.Client);
        var installed = Path.Combine(contentRoot, SceneAssetsItem);
        await DownloadManifestItem(request.Id, SceneAssetsItem, manifestId, session.Client, cdn, key, servers,
            staging, installed, Math.Clamp(request.Concurrency, 1, 16), cancellation, SceneAssetsDepotId, "assets/");
        var folder = Install(staging, installed);
        Emit(new { v = 1, id = request.Id, type = "itemDone", itemId = SceneAssetsItem, folder, manifestId = manifestId.ToString() });
        Emit(new { v = 1, id = request.Id, type = "done" });
    }

    /// The manifest Steam currently publishes for the depot, from the app's product info.
    private static async Task<ulong> PublicManifest(SteamClient client, CancellationToken cancellation)
    {
        var apps = client.GetHandler<SteamApps>() ?? throw new ServiceFailure("protocol");
        var tokens = await apps.PICSGetAccessTokens(WallpaperEngineAppId, null).ToTask().WaitAsync(cancellation);
        tokens.AppTokens.TryGetValue(WallpaperEngineAppId, out var token);
        var info = await apps.PICSGetProductInfo(new SteamApps.PICSRequest(WallpaperEngineAppId, token), null)
            .ToTask().WaitAsync(cancellation);
        var app = info.Results?.SelectMany(result => result.Apps)
            .FirstOrDefault(entry => entry.Key == WallpaperEngineAppId).Value ?? throw new ServiceFailure("connection");
        var gid = app.KeyValues["depots"][SceneAssetsDepotId.ToString()]["manifests"]["public"]["gid"].AsString();
        return ulong.TryParse(gid, out var manifest) && manifest != 0 ? manifest : throw new ServiceFailure("unavailable");
    }
}
