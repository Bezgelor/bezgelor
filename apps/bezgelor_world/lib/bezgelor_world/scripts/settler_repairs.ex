defmodule BezgelorWorld.Scripts.SettlerRepairs do
  @moduledoc """
  The Settlers' broken and unbuilt objects ("Generic Minfrastructure - Settler"): a Settler who
  uses one (the generic Activate spell 1817) repairs or builds it. The repaired form stands in its
  place for `repaired_ms/0` (10 minutes), then the broken object comes back. Issue 993: a Broken
  Banner, a Broken Scanbot and others "cast, then nothing happens".

  The client data has both halves but nothing joining them: the broken objects are captured
  (Broken Banner Exile 26306, Dominion 26293, Broken Science Bot 26320, ...), the repaired forms
  mostly are not (Exile Banner 26305 is captured once, standing apart), and no table, spell effect
  or path mission names one from the other. So retail swapped them server-side, as with the
  Settler fire pits (`BezgelorWorld.Scripts.SettlerFirePits`, which this follows).

  **Guess** (docs/design/designed-values.md, Paths, "Settler repairs"; the owner's call on the
  issue, option A, 2026-12-14): the pairs come from the Creature2 descriptions alone ("Broken
  Banner Exile" and "Exile Banner", "Broken Science Bot" and "Repaired Science Bot", "Unbuilt
  Street Lamp DOM" and "Street Lamp - DOM"). A broken object with no single named counterpart (a
  fence with no matching fence, a shrine with two parts, a dining set) is left out. Shade's Eve's
  Occult Items are the one pair a capture shows: of the 21 places one holds, on the same spot, a
  Shade's Eve Shrine with two Shadelings 3 m from it, so those stand with it (`beside/0`). Only a Settler
  repairs; the repaired form keeps the broken one's position and facing. Its entity type follows
  its Creature2 CreationTypeEnum as the captures show it (20 is captured as SimpleCollidable 32,
  as the Exile Banner and the Protostar Generator are; any other as Simple 10). Logs `[Repair]`.
  """
  use BezgelorWorld.Script, map: [22, 51, 426, 870, 990, 1061, 1387]

  require Logger

  alias BezgelorWorld.Script.Context

  @settler 1
  @repaired_ms 600_000
  @simple 10
  @simple_collidable 32

  # broken or unbuilt Creature2 => its repaired or built form, paired by description
  @pairs %{
    # Broken Banner Exile, Dominion, Chua => Exile Banner, Dominion Banner, Dominion Chua Banner
    26_306 => 26_305,
    26_293 => 26_287,
    26_311 => 26_312,
    # Broken Science Bot => Repaired Science Bot
    26_320 => 26_321,
    # Broken Fence (Rowsdower/Draken), (Rowsdower/Chua) => Fence (Draken), Fence (Chua)
    27_380 => 27_381,
    27_383 => 27_382,
    # Broken Vigilant Church Statue => Vigilant Church Statue
    27_406 => 27_405,
    # Sleeping Bag (Closed) => Sleeping Bag (Open)
    27_472 => 27_473,
    # Untended Blue Cup Flowers, Untended Yellow Flowers => Well Kept ...
    31_438 => 31_439,
    33_857 => 33_858,
    # Empty Flower Pot, Empty Flower Pot 1 => Filled Flower Pot, Filled Flower Pot 1
    31_535 => 31_536,
    33_765 => 33_766,
    # Unbuilt Furniture (bed) Exile => Aurin Bed Exile; (bed) Dom => Bed Dom
    31_544 => 31_545,
    62_692 => 62_690,
    # Unbuilt Pipe => Pipe Built; Empty Bowl => Fruit Bowl Built
    33_749 => 33_750,
    33_760 => 33_761,
    # Broken Totem 1, 2, 3 (Draken) => Draken Totem 1, 2, 3
    35_253 => 35_254,
    35_257 => 35_258,
    35_259 => 35_260,
    # Unbuilt Street Lamp DOM, Exile => Street Lamp - DOM, - Exile
    38_504 => 38_491,
    46_500 => 46_499,
    # Protostar Generator(Broken) => Protostar Generator(fixed)
    39_140 => 39_143,
    # Unbuilt Tent Aurin => Aurin Tent; Unbuilt Outpost, - Exile => Dominion Tent, Exile Tent
    48_671 => 48_674,
    48_886 => 48_888,
    48_923 => 48_924,
    # Unbuilt Generator => Generator - Dominion; the Exile one => Generator(fixed) - Exile
    51_480 => 51_482,
    56_084 => 56_086,
    # Bunker-in-a-Box Exile, DOM => Bunker - Exile, - Dom
    55_026 => 55_028,
    55_027 => 55_029,
    # Unbuilt Wayfinder Pylon / Mile Marker => the Wayfinder Pylon / Mile Marker of the same place
    58_440 => 58_443,
    58_441 => 58_444,
    58_442 => 58_445,
    58_457 => 58_455,
    58_458 => 58_456,
    52_975 => 52_982,
    58_513 => 58_514,
    58_533 => 58_534,
    58_546 => 58_547,
    58_553 => 58_554,
    58_569 => 58_570,
    # Shade's Eve Topiary - Uncut => Shade's Eve Topiary
    65_205 => 65_201,
    # Occult Items => Shade's Eve Shrine
    65_342 => 65_346,
    # Unbuilt Sleeping Pod => Sleeping Pod
    67_626 => 67_625
  }

  @broken Map.keys(@pairs)

  # What stands beside a built object: {creature, where from the object, yaw}, as captured in
  # Celestion. Every Occult Items faces the same way, so the places need no turning.
  @beside %{
    65_346 => [{65_326, {-2.99, 0.0, 0.05}, -1.553}, {65_326, {-0.05, 0.0, -2.99}, -3.124}]
  }

  @doc "Each broken or unbuilt Creature2 id and the repaired form that replaces it."
  def pairs, do: @pairs

  @doc "What comes and goes with a repaired form: `%{creature_id => [{creature_id, offset, yaw}]}`."
  def beside, do: @beside

  @doc "How long a repaired object stands before the broken one comes back (ms)."
  def repaired_ms, do: @repaired_ms

  @impl true
  def on_load(_ctx), do: {[], %{next: 1}}

  @impl true
  def on_activate(
        %{type: :player, path: @settler} = player,
        %{creature_id: id} = unit,
        _kind,
        ctx
      )
      when id in @broken do
    s = Context.state(ctx)
    n = s.next
    repaired = Map.fetch!(@pairs, id)
    {yaw, _, _} = unit.rotation || {0.0, 0.0, 0.0}
    broken = %{creature_id: id, position: unit.position, yaw: yaw}

    Logger.info(
      "[Repair] #{player.name} repairs #{unit.guid} (#{id}) into #{repaired} at #{inspect(unit.position)}"
    )

    {x, y, z} = unit.position

    company =
      for {creature_id, {dx, dy, dz}, yaw} <- Map.get(@beside, repaired, []),
          do: {:spawn, creature_id, {x + dx, y + dy, z + dz}, %{tag: {:repaired, n}, yaw: yaw}}

    actions =
      [
        {:despawn, unit.guid},
        {:spawn, repaired, unit.position,
         %{tag: {:repaired, n}, yaw: yaw, entity_type: entity_type(repaired)}}
      ] ++ company ++ [{:timer, {:back, n}, @repaired_ms, broken}]

    {actions, %{s | next: n + 1}}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:back, n}, broken, _ctx) do
    [
      {:despawn, {:spawned, {:repaired, n}}},
      {:spawn, broken.creature_id, broken.position,
       %{yaw: broken.yaw, entity_type: entity_type(broken.creature_id)}}
    ]
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @doc "The entity type a repaired or broken object is spawned as: 32 for CreationTypeEnum 20, else 10."
  def entity_type(creature_id) do
    case BezgelorData.get_creature(creature_id) do
      {:ok, %{creation_type: 20}} -> @simple_collidable
      _ -> @simple
    end
  end
end
