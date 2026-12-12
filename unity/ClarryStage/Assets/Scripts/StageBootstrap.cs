using UnityEngine;

namespace ClarryStage
{
    /// <summary>
    /// The whole stage grows out of code, so the project needs nobody to arrange a scene first:
    /// open it, press Play, and it builds its own canvas. That also keeps this directory free of
    /// binary scene assets, which is the difference between a repository people can read and one
    /// they can only open.
    ///
    /// Two views now share this door. The world is the room itself, seen from inside; the view is
    /// the row of cards, seen from the audience. The room is the default because a house of people
    /// standing in it is what this project is about; the cards stay because they are still the
    /// clearest way to read six attributes at once.
    /// </summary>
    public static class StageBootstrap
    {
        /// <summary>False drops back to the flat card stage, for comparing the two.</summary>
        public static bool UseWorld = true;

        [RuntimeInitializeOnLoadMethod(RuntimeInitializeLoadType.AfterSceneLoad)]
        static void Boot()
        {
            if (UseWorld)
            {
                if (Object.FindObjectOfType<StageWorld>() != null) return;

                var go = new GameObject("ClarryStage");
                Object.DontDestroyOnLoad(go);
                go.AddComponent<StageWorld>();
                return;
            }

            if (Object.FindObjectOfType<StageView>() != null) return;

            var cards = new GameObject("ClarryStage");
            Object.DontDestroyOnLoad(cards);
            cards.AddComponent<StageView>();
        }
    }
}
