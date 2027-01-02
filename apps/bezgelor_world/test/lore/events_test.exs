defmodule BezgelorWorld.Lore.EventsTest do
  @moduledoc """
  Lore and exploration as the progress engine runs them: a datacube pickup
  saves, tells the client and counts for achievements; walking reveals the
  zone map; entering a zone sends its welcome tutorial once; quests,
  path missions and achievements open Galactic Archive entries.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.Lore, as: P
  alias BezgelorWorld.Lore.Events
  alias BezgelorWorld.Progress.{Achievements, Engine}

  @now ~U[2026-10-11 12:00:00Z]
  @exile 167
  @dominion 166

  defp state(opts \\ []) do
    Engine.new(
      1,
      "Tester",
      %{
        level: Keyword.get(opts, :level, 3),
        race: 1,
        class: 1,
        faction_id: Keyword.get(opts, :faction, @exile),
        active_path: 0,
        world_id: 426,
        world_zone_id: Keyword.get(opts, :zone, 35)
      },
      %{
        achievements: [],
        titles: [],
        active_title: 0,
        reputations: %{},
        lore: Keyword.get(opts, :lore, %{})
      }
    )
  end

  defp handle(state, event), do: Engine.handle(state, event, @now)
  defp command(state, command), do: Engine.command(state, command, @now)
  defp sent(effects, module), do: for({:send, %^module{} = p} <- effects, do: p)

  describe "datacube pickup" do
    test "saves, tells the client, logs and counts" do
      {state, effects} = handle(state(), {:activate, 11_098, 0, :plain})

      assert state.lore.datacubes == %{{:datacube, 5} => 0x7FFF_FFFF}
      assert {:save_datacube, 0, 5, 0x7FFF_FFFF} in effects
      assert [%P.Datacube{datacube_id: 5, progress: 0x7FFF_FFFF}] = sent(effects, P.Datacube)
      assert Enum.any?(effects, &match?({:log, :info, "[Lore] Tester found datacube 5" <> _}, &1))

      assert Enum.any?(effects, fn
               {:telemetry, [:bezgelor, :lore, :datacube], _, %{datacube_id: 5, complete: true}} -> true
               _ -> false
             end)
    end

    test "a journal volume sends a volume update and is saved as kind 2" do
      {state, effects} = handle(state(), {:activate, 37_235, 0, :cast})
      assert {:save_datacube, 2, 39, 1} in effects
      assert [%P.DatacubeVolume{datacube_id: 39, progress: 1}] = sent(effects, P.DatacubeVolume)
      assert state.lore.datacubes[{:volume, 39}] == 1
    end

    test "the same pickup twice sends nothing the second time" do
      {state, _} = handle(state(), {:activate, 11_098, 0, :plain})
      {_state, effects} = handle(state, {:activate, 11_098, 0, :plain})
      assert sent(effects, P.Datacube) == []
      refute Enum.any?(effects, &match?({:save_datacube, _, _, _}, &1))
    end

    test "using an ordinary creature changes no lore" do
      {state, effects} = handle(state(), {:activate, 1, 0, :cast})
      assert state.lore.datacubes == %{}
      assert sent(effects, P.Datacube) == []
    end

    test "a creature naming a datacube that is not in the table is ignored with a warning" do
      # Creature2 rows reference datacube 357, which Datacube.tbl lacks
      creature = Enum.find(BezgelorData.Store.list(:creature_datacubes), &(&1.datacubeId == 357))

      if creature do
        {state, effects} = handle(state(), {:activate, creature.id, 0, :cast})
        assert state.lore.datacubes == %{}
        assert Enum.any?(effects, &match?({:log, :warning, _}, &1))
      end
    end
  end

  describe "achievements for interacting (types 15, 16, 82)" do
    test "a lockbox achievement completes on the object's creature id" do
      # 1844 Don't Touch Anything!: type 15, objectId = creature 30056, Dominion (prerequisite 18)
      {state, effects} = handle(state(faction: @dominion), {:activate, 30_056, 0, :cast})
      assert Achievements.completed?(state.achievements, 1844)
      assert Enum.any?(effects, &match?({:save_achievements, _}, &1))
    end

    test "not for the other faction" do
      {state, _} = handle(state(), {:activate, 30_056, 0, :cast})
      refute Achievements.completed?(state.achievements, 1844)
    end

    test "the lore journals checklist (type 16) fills in as the zone's objects are used" do
      # 2128 Datacubes of Auroria (Dominion): checklist of the Auroria datacube creatures 25461..25480
      {state, _} = handle(state(faction: @dominion), {:activate, 25_461, 0, :plain})
      refute Achievements.completed?(state.achievements, 2128)
      assert %{data0: 1} = state.achievements.rows[2128]

      {state, _} = handle(state, {:activate, 25_462, 0, :plain})
      assert %{data0: 3} = state.achievements.rows[2128]
    end
  end

  describe "the zone map" do
    @pod {4110.7099609375, -660.8599853515625, -5145.47998046875}

    test "moving reveals hex groups, saves them and sends the map" do
      {state, effects} = handle(state(), {:position, @pod})

      assert [{:save_hex_groups, 1, groups}] = Enum.filter(effects, &match?({:save_hex_groups, _, _}, &1))
      assert groups != []
      assert MapSet.new(groups) == state.lore.zone_map[1]
      assert [%P.ZoneMap{zone_map_id: 1, bits: bits}] = sent(effects, P.ZoneMap)
      assert byte_size(bits) > 0
    end

    test "the same place again reveals nothing" do
      {state, _} = handle(state(), {:position, @pod})
      {_state, effects} = handle(state, {:position, @pod})
      assert effects == []
    end

    test "the zone hears how much of the map is revealed, after the client got the map, and at each zone entry" do
      {state, effects} = handle(state(), {:position, @pod})
      groups = MapSet.size(state.lore.zone_map[1])
      news = {:zone_map_revealed, 1, groups}

      map_or_news? = &(match?({:send, %P.ZoneMap{}}, &1) or elem(&1, 0) == :zone_map_revealed)

      assert [{:send, %P.ZoneMap{zone_map_id: 1}}, ^news] = Enum.filter(effects, map_or_news?)

      refute {:zone_map_complete, 1} in effects

      {state, effects} = handle(state, {:zone_entered, [35], 426})
      assert news in effects

      # The whole map is complete, and no longer only revealed.
      {state, :ok, effects} = command(state, {:reveal_map, 1})
      assert Enum.count(effects, &(&1 == {:zone_map_complete, 1})) == 1
      refute Enum.any?(effects, &(elem(&1, 0) == :zone_map_revealed))

      {_state, effects} = handle(state, {:zone_entered, [35], 426})
      assert {:zone_map_complete, 1} in effects
      refute Enum.any?(effects, &(elem(&1, 0) == :zone_map_revealed))
    end

    test "a zone whose map the player has not seen is no news" do
      {_state, effects} = handle(state(), {:zone_entered, [35], 426})
      refute Enum.any?(effects, &(elem(&1, 0) in [:zone_map_revealed, :zone_map_complete]))
    end

    test "a position with no known zone map does nothing" do
      s = put_in(state().character[:world_id], 1)
      s = put_in(s.character[:world_zone_id], 0)
      assert {_state, []} = handle(s, {:position, @pod})
    end

    test "revealing the whole map completes the Map Maker achievement" do
      # 3494 Map Maker: Northern Wilds (type 53, MapZone 1, Exile)
      {state, result, effects} = command(state(), {:reveal_map, 1})
      assert result == :ok
      assert Achievements.completed?(state.achievements, 3494)
      assert Enum.any?(effects, &match?({:save_hex_groups, 1, _}, &1))
    end
  end

  describe "tutorials" do
    test "entering a zone sends its welcome tutorial once" do
      {state, effects} = handle(state(), {:zone_entered, [35], 426})

      assert [%P.Tutorial{tutorial_id: 332}] = sent(effects, P.Tutorial)
      assert {:save_tutorial, 332} in effects
      assert MapSet.member?(state.lore.tutorials, 332)

      {_state, again} = handle(state, {:zone_entered, [35], 426})
      assert sent(again, P.Tutorial) == []
    end

    test "a sub-zone sends the tutorial of its parent too" do
      {_state, effects} = handle(state(), {:zone_entered, [593, 35], 426})
      assert Enum.map(sent(effects, P.Tutorial), & &1.tutorial_id) |> Enum.sort() == [233, 332]
    end

    test "a tutorial already sent (loaded from the store) isn't sent again" do
      s = state(lore: %{tutorials: [332]})
      {_state, effects} = handle(s, {:zone_entered, [35], 426})
      assert sent(effects, P.Tutorial) == []
    end

    test "a zone with no tutorial sends none" do
      {_state, effects} = handle(state(), {:zone_entered, [1], 426})
      assert sent(effects, P.Tutorial) == []
    end

    test "a forced send ignores what was sent; reset forgets" do
      {state, result, effects} = command(state(lore: %{tutorials: [332]}), {:send_tutorial, 332})
      assert result == :ok
      assert [%P.Tutorial{tutorial_id: 332}] = sent(effects, P.Tutorial)

      {state, :ok, effects} = command(state, {:reset_tutorials, :all})
      assert {:delete_tutorials, :all} in effects
      assert MapSet.size(state.lore.tutorials) == 0

      assert {_, {:error, :unknown_tutorial}, []} = command(state, {:send_tutorial, 999_999})
    end
  end

  describe "the Galactic Archive" do
    test "completing a quest opens its entries and tells the client" do
      {state, effects} = handle(state(), {:quest_complete, 3780})

      assert Enum.any?(effects, &match?({:save_archive, 3, _, 0}, &1))
      updates = sent(effects, P.ArchiveUpdate)
      assert Enum.any?(updates, &(&1.article_id == 3))
      assert BezgelorWorld.Lore.Archive.entry_unlocked?(state.lore.archive, 8)
    end

    test "a path mission opens an entry" do
      {state, _effects} = handle(state(), {:path_mission_done, 71})
      assert BezgelorWorld.Lore.Archive.entry_unlocked?(state.lore.archive, 53)
    end

    test "completing an achievement opens an entry, and the entry's title is granted" do
      # Achievement 1049 opens entry 3 (article 2). Finish article 2 and its title (47) follows.
      {state, _} = command(state(), {:unlock_archive_entry, 4}) |> then(fn {s, _r, e} -> {s, e} end)
      {state, _, effects} = command(state, {:unlock_archive_entry, 5})
      {state, :ok, effects2} = command(state, {:unlock_archive_entry, 3})

      all = effects ++ effects2
      assert Enum.any?(all, &match?({:save_titles, _}, &1))
      assert BezgelorWorld.Progress.Titles.owned_ids(state.titles) |> Enum.member?(47)
    end

    test "viewing an article is saved and echoed" do
      {state, _, _} = command(state(), {:unlock_archive_entry, 3})
      {_state, :ok, effects} = command(state, {:view_archive_article, 2})
      assert Enum.any?(effects, &match?({:save_archive, 2, _, _}, &1))
      assert [%P.ArchiveUpdate{article_id: 2, viewed_flags: viewed, unlocked_flags: unlocked}] = sent(effects, P.ArchiveUpdate)
      assert viewed == unlocked
    end

    test "viewing an article that is not unlocked is refused" do
      assert {_, {:error, :not_unlocked}, []} = command(state(), {:view_archive_article, 2})
    end

    test "an unknown entry is refused" do
      assert {_, {:error, :unknown_entry}, []} = command(state(), {:unlock_archive_entry, 999_999})
    end
  end

  describe "admin commands" do
    test "grant and revoke a datacube" do
      {state, :ok, effects} = command(state(), {:grant_datacube, :datacube, 5})
      assert {:save_datacube, 0, 5, 0x7FFF_FFFF} in effects

      {state, :ok, effects} = command(state, {:revoke_datacube, :datacube, 5})
      assert {:delete_datacube, 0, 5} in effects
      assert state.lore.datacubes == %{}
      assert [%P.DatacubeList{datacubes: [], volumes: []}] = sent(effects, P.DatacubeList)

      assert {_, {:error, :not_found}, []} = command(state, {:revoke_datacube, :datacube, 5})
      assert {_, {:error, :unknown_datacube}, []} = command(state, {:grant_datacube, :datacube, 999_999})
    end

    test "revoking an archive article sends zero flags and deletes the row" do
      {state, _, _} = command(state(), {:unlock_archive_entry, 3})
      {state, :ok, effects} = command(state, {:revoke_archive_article, 2})
      assert {:delete_archive, 2} in effects
      assert [%P.ArchiveUpdate{article_id: 2, unlocked_flags: 0, viewed_flags: 0}] = sent(effects, P.ArchiveUpdate)
      assert state.lore.archive == %{}
    end

    test "hiding the map deletes the rows and sends an empty map" do
      {state, :ok, _} = command(state(), {:reveal_map, 1})
      {state, :ok, effects} = command(state, {:hide_map, :all})
      assert {:delete_hex_groups, :all} in effects
      assert [%P.ZoneMap{bits: bits}] = sent(effects, P.ZoneMap)
      assert bits == :binary.copy(<<0>>, byte_size(bits))
      assert state.lore.zone_map == %{}
    end

    test "an unknown map zone is refused" do
      assert {_, {:error, :unknown_map_zone}, []} = command(state(), {:reveal_map, 999_999})
    end

    test "commands are recognised" do
      assert Events.command?({:grant_datacube, :datacube, 1})
      refute Events.command?({:grant_title, 1})
    end
  end
end
