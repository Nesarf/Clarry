namespace Clarry.Core;

/// <summary>
/// Starting a game and making its result stick, in one place.
///
/// Four HTTP endpoints used to carry their own copy of both halves: build the game, then walk
/// its effects into the six attributes and write a line per player. Once an order can also
/// start a game, two copies become two ways for the same interlude to land differently -- one
/// paying insight and the other not -- and there would be no test that could see it.
///
/// The games themselves stay pure: they read the world, return a result, touch nothing.
/// Deciding what a result means for a character belongs here, and only here.
/// </summary>
public static class MiniGames
{
    /// <summary>Every interlude id, in the order the documents introduce them.</summary>
    public static readonly IReadOnlyList<string> Ids = new[] { "card-duel", "vigil", "civ-like", "board" };

    /// <summary>
    /// Builds a game from the name an agent would use. Null means the name is not one of ours,
    /// which is a fact the caller should treat as "no such game", not as an error: an agent
    /// inventing a game it was never given goes through the activity path instead.
    /// </summary>
    public static IMiniGame? Create(string? id) => id?.Trim().ToLowerInvariant() switch
    {
        "card-duel" or "card" or "duel" => new CardDuelGame(),
        "vigil" or "watch" => new VigilGame(),
        "civ-like" or "civ" or "4x" => new CivLikeGame(),
        "board" or "monopoly" => new BoardGame(),
        _ => null
    };

    /// <summary>How many people a game needs at least, or null when the id is not ours.</summary>
    public static int? MinPlayers(string? id) => id?.Trim().ToLowerInvariant() switch
    {
        "card-duel" or "card" or "duel" => 2,
        "vigil" or "watch" => 2,
        "civ-like" or "civ" or "4x" => 1,
        "board" or "monopoly" => 2,
        _ => null
    };

    /// <summary>
    /// Applies a finished game's effects and leaves one line per player in their own history.
    /// Returns how many people it actually touched, so a caller can tell "nobody was affected"
    /// apart from "the game decided nothing".
    /// </summary>
    public static int Apply(World world, MiniGameResult result, string? note = null)
    {
        ArgumentNullException.ThrowIfNull(world);
        ArgumentNullException.ThrowIfNull(result);

        var applied = 0;
        foreach (var (id, delta) in result.Effects)
        {
            var c = world.Find(id);
            if (c is null) continue;

            // All five, unconditionally. Each game only fills the fields it means to move, so an
            // unused one is already zero -- and listing them all is how the vigil's poise survives
            // a refactor that a copy-paste of the other three would have dropped.
            c.Attributes.Poise = Attributes.Clamp(c.Attributes.Poise + delta.Poise);
            c.Attributes.Insight = Attributes.Clamp(c.Attributes.Insight + delta.Insight);
            c.Attributes.Renown = Attributes.Clamp(c.Attributes.Renown + delta.Renown);
            c.Attributes.Strain = Attributes.Clamp(c.Attributes.Strain + delta.Strain);
            c.Attributes.Reserve = Attributes.Clamp(c.Attributes.Reserve + delta.Reserve);

            if (!string.IsNullOrWhiteSpace(note)) world.Record(id, "game", note, null);
            applied++;
        }
        return applied;
    }
}
