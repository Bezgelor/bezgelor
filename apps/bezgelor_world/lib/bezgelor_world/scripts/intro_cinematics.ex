defmodule BezgelorWorld.Scripts.IntroCinematic do
  @moduledoc """
  The shape of NexusForever's zone intro map scripts (Northern Wilds, Everstar
  Grove, Crimson Isle, Levian Bay): when a player is added to the map and has
  never had the zone's first quest, its arrival cinematic plays
  (`player.QuestManager.GetQuestState(quest) == null` ->
  `CinematicManager.QueueCinematic`). `use` it with `map:`, `quest:` and
  `cinematic:`.

  `hide_during:` (Creature2 ids, default none) takes those world units out of the
  arriving player's view while their cinematic plays, for them alone, and brings them
  back when the client reports it Ended, or `hold_ms:` after it started if it never
  does (designed: a world unit that stands for something the cinematic shows arriving;
  Levian Bay's landed transport and Everstar Grove's landed Aurin ship,
  `docs/design/designed-values.md`). The cinematic's own hide-all does not reach them: the
  client leaves out of it every unit whose id is in the cinematic actors' range,
  0x4000_0000 to 0x7FFF_FFFF (WildStar64.exe 0x140459330), and our creatures' ids are in it
  (`BezgelorCore.EntityId`). Other players see
  the units as always; a player who leaves keeps nothing (the hidden set belongs to
  their stay in the zone).
  """

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      use BezgelorWorld.Script, map: Keyword.fetch!(opts, :map)

      @quest Keyword.fetch!(opts, :quest)
      @cinematic Keyword.fetch!(opts, :cinematic)
      @hide_during Keyword.get(opts, :hide_during, [])
      @hold_ms Keyword.get(opts, :hold_ms, 60_000)

      @doc "The quest whose absence plays the intro."
      def quest, do: @quest

      @doc "The intro cinematic."
      def cinematic, do: @cinematic

      @doc "The Creature2 ids kept out of the arriving player's view while the intro plays."
      def hide_during, do: @hide_during

      @impl true
      def on_add_to_map(%{type: :player, guid: guid}, ctx) do
        if quest_state(ctx, guid, @quest) == nil do
          case @hide_during do
            [] ->
              [{:cinematic, guid, @cinematic}]

            ids ->
              Enum.map(ids, &{:hide_from, guid, {:creature_id, &1}}) ++
                [{:cinematic, guid, @cinematic}, {:timer, {:intro_hold, guid}, @hold_ms, guid}]
          end
        else
          :ok
        end
      end

      def on_add_to_map(_entity, _ctx), do: :ok

      if @hide_during != [] do
        @impl true
        def on_cinematic_end(guid, @cinematic, _ctx),
          do: show(guid) ++ [{:cancel_timer, {:intro_hold, guid}}]

        def on_cinematic_end(_guid, _cinematic, _ctx), do: :ok

        @impl true
        def on_timer({:intro_hold, guid}, guid, _ctx), do: show(guid)
        def on_timer(_name, _data, _ctx), do: :ok

        defp show(guid), do: Enum.map(@hide_during, &{:show_to, guid, {:creature_id, &1}})
      end
    end
  end
end

defmodule BezgelorWorld.Scripts.NorthernWildsMapScript do
  @moduledoc """
  Northern Wilds (world 426; NF `NorthernWildsMapScript`): the arrival
  cinematic for an Exile who hasn't had "Reporting for Duty" (3480). NF's TODO
  (OnEnterZone for the empowered tower) stays open.
  """
  use BezgelorWorld.Scripts.IntroCinematic,
    map: 426,
    quest: 3480,
    cinematic: BezgelorWorld.Cinematic.NorthernWildsOnCreate
end

defmodule BezgelorWorld.Scripts.EverstarGroveMapScript do
  @moduledoc "Everstar Grove (world 990; NF `EverstarGroveMapScript`): the arrival cinematic without \"Nature's Uprising\" (6296)."
  use BezgelorWorld.Scripts.IntroCinematic,
    map: 990,
    quest: 6296,
    cinematic: BezgelorWorld.Cinematic.EverstarGroveOnCreate,
    # The landed ship (GC035 - Aurin Arrival - Aurin Ship): the cinematic lands its own copy (an
    # actor of the same creature) in the same place.
    hide_during: [48_242],
    # The cinematic's 15_333 ms plus the zone's 15 s grace for a cinematic never reported finished.
    hold_ms: 30_333
end

defmodule BezgelorWorld.Scripts.CrimsonIsleMapScript do
  @moduledoc """
  Crimson Isle (world 870; NF `CrimsonIsleMapScript`): the arrival cinematic
  without "Mind the Mines, Scrap the Scrab" (5593). NF's TODO (OnEnterZone for
  the Crash Site objective, zone 1611) stays open.
  """
  use BezgelorWorld.Scripts.IntroCinematic,
    map: 870,
    quest: 5593,
    cinematic: BezgelorWorld.Cinematic.CrimsonIsleOnCreate
end

defmodule BezgelorWorld.Scripts.LevianBayMapScript do
  @moduledoc "Levian Bay (world 1387; NF `LevianBayMapScript`): the arrival cinematic without \"Lighting the Way\" (6780)."
  use BezgelorWorld.Scripts.IntroCinematic,
    map: 1387,
    quest: 6780,
    cinematic: BezgelorWorld.Cinematic.LevianBayOnCreate,
    # The landed transport (GC028 - Cassian Arrival - Landed Transport Ship): the cinematic lands
    # its own copy (actor 50442), and the world unit stood there before the landing (production report 21).
    hide_during: [50_576],
    # The cinematic's 34_033 ms plus the zone's 15 s grace for a cinematic never reported finished.
    hold_ms: 49_033
end

# The New Player Experience (world 3460) is BezgelorWorld.Scripts.TutorialMap.
