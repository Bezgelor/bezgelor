defmodule BezgelorWorld.Cinematic.LoppWedding do
  @moduledoc """
  "GC241 - Lopp Wedding": Dak-Buun joins Dawa and Kamala before their guests in Wigwalli Village. The end of "A Shiny
  Wedding at Last" (5547, Whitevale), whose step says "Observe Dawa and Kamala exchange vows"
  (`BezgelorWorld.Scripts.LoppWedding`).

  No capture and no recording holds it: it is a reconstruction from the client's data.

  From the client data:

    * the actors, Creature2 72189 (camera), 72190 (Dak-Buun), 72191 (groom), 72192 (bride), 72193 to 72196 (guests), 72915 and
      72916 (guests), 72441 (props), 72917 (gems) and 72918 (sunglasses), and their sequence's 88.8 s;
    * the camera's attachments 7 to 25 are its nineteen shots, with their cuts;
    * the sound, VisualEffect 49563 (Play_GC241_LoppWedding_FullMix), and the subtitles, LocalizedText 750103 to 750123;
    * who says each line, from the moving mouths of the models.

  Derived: where it stands, WorldLocation2 50875, which no table names: it is Dak-Buun's own place at the altar (17947), and his model
  stands in the scene's middle. Guessed: when each subtitle comes, fitted to the mouths and the cuts.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorWorld.Cinematic.ShiphandScene

  @duration 88_833
  @scene %{
    origin: {3600.280029296875, -936.4747924804688, -552.3870239257812},
    duration: @duration,
    fade: {1_000, 1_000},
    actors: [
      72_189,
      72_190,
      72_191,
      72_192,
      72_193,
      72_194,
      72_195,
      72_196,
      72_915,
      72_916,
      72_441,
      72_917,
      72_918
    ],
    props_away: [],
    shots: [
      {7, 0},
      {8, 3_167},
      {9, 8_433},
      {10, 13_833},
      {11, 19_733},
      {12, 26_900},
      {13, 31_167},
      {14, 32_967},
      {15, 35_433},
      {16, 36_700},
      {17, 39_233},
      {18, 41_800},
      {19, 53_700},
      {20, 56_900},
      {21, 60_300},
      {22, 63_767},
      {23, 67_067},
      {24, 72_000},
      {25, 74_533}
    ],
    sound: 49_563,
    texts: [
      {750_103, 4_000, 8_200},
      {750_104, 8_400, 13_800},
      {750_105, 13_900, 16_600},
      {750_106, 16_700, 19_600},
      {750_114, 20_000, 22_000},
      {750_118, 22_300, 24_500},
      {750_107, 29_900, 32_800},
      {750_115, 33_000, 35_400},
      {750_116, 36_000, 39_200},
      {750_117, 40_000, 42_300},
      {750_119, 47_400, 50_000},
      {750_120, 50_200, 52_600},
      {750_121, 53_700, 56_800},
      {750_122, 57_300, 59_500},
      {750_123, 60_400, 63_000},
      {750_108, 64_600, 67_000},
      {750_109, 71_000, 73_500},
      {750_110, 74_500, 78_500},
      {750_111, 79_100, 81_700},
      {750_112, 82_000, 84_200},
      {750_113, 84_400, 88_300}
    ],
    effects: []
  }

  @impl true
  def build(viewer), do: ShiphandScene.build(viewer, @scene)

  @doc "How long it runs (ms)."
  def duration_ms, do: @duration
end
