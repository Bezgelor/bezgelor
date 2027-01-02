defmodule BezgelorWorld.Scripts.ExplorersUnionMuseumTest do
  @moduledoc """
  The seven artifacts of the Explorers Union Headquarters in Sylvan Glade, Celestion, show their cards (#1443). They are
  records of `designed_object_panels.json` (`BezgelorWorld.ObjectPanels`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Names, Store}
  alias BezgelorWorld.ObjectPanels
  alias BezgelorWorld.Script.Registry

  # `{Creature2, the first words of its card, the card's text}`
  @artifacts [
    {47_944, "Eldan Tech Fragments", 438_324},
    {47_951, "The Arm of the Blademother", 438_327},
    {47_952, "Eldan Lockbox", 438_338},
    {47_953, "Pre-Ascension Eldan Sword", 438_343},
    {47_954, "The Scroll of the Masters", 438_344},
    {47_955, "Eldan Datachron", 438_346},
    {47_956, "Shrine-Maiden Statue", 438_347}
  ]
  @hall {2680.0, -929.0, -2525.0}

  # Letters only: "Shrine Maiden Statue" is "Shrine-Maiden Statue" on its card.
  defp plain(text), do: text |> String.downcase() |> String.replace(~r/[^a-z]/, "")

  test "each card opens with the name of its artifact" do
    cards = for %{creature_id: id, text_id: text} <- ObjectPanels.all(), into: %{}, do: {id, text}

    for {id, opening, text_id} <- @artifacts do
      {:ok, creature} = Store.get_creature_full(id)
      name = Names.text(creature.localizedTextIdName)
      card = Names.text(text_id)

      assert cards[id] == text_id
      assert String.starts_with?(card, opening)
      assert String.contains?(plain(opening), plain(name))
    end
  end

  test "a player who reads an artifact gets its card, each time" do
    id = 73_600 + System.unique_integer([:positive])

    bindings =
      for {creature, _, _} <- @artifacts,
          {module, args} <- Registry.lookup(:creature, creature),
          do: {:creature, [creature], module, args}

    zone = start_zone(world_id: 51, instance_id: 836_000 + id, scripts: bindings)

    player =
      enter(zone, connection(),
        id: id,
        position: @hall,
        character: [level: 11, faction_id: 167, world_zone_id: 1332]
      )

    _ = collect_packets(300)

    for {{creature, _, text_id}, n} <- Enum.with_index(@artifacts, 1) do
      [%{entity: %{guid: unit, position: at}}] = creatures_of(zone, creature, @hall, 60.0)
      Instance.player_moved(zone, player, at, nil)
      Instance.activate_unit(zone, player, unit, :cast, 300 + n)

      # text, no random line, no actors, no sound, window 1 (Default), 15 s, style 0
      assert <<^text_id::little-32, 0::little-32, 0, 0::little-32, 1::little-32,
               15_000::little-32, 0::little-32>> =
               await_packet(:server_story_panel_custom_show, 5_000)
    end
  end
end
