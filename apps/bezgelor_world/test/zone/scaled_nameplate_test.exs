defmodule BezgelorWorld.Zone.ScaledNameplateTest do
  @moduledoc """
  What the other players' nameplates and target frames of a player are drawn from: its maximum
  health (property 7), its shield (Stat 20) and shield capacity (property 41), on its create and
  when rally or mentoring changes them (#2579).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerResources}

  # Stormtalon's Lair, a level 20 dungeon.
  @stormtalon 382
  # A level 50 shield: 11250 capacity, 2250 at an effective level of 10.
  @shield_item %{item_id: 20_295, slot: 15}
  @view 200.0

  setup do
    previous = Application.get_env(:bezgelor_world, :player_view)
    Application.put_env(:bezgelor_world, :player_view, range: @view)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_world, :player_view, previous),
        else: Application.delete_env(:bezgelor_world, :player_view)
    end)
  end

  for {label, range} <- [{"with a view range", 200.0}, {"zone-wide", 0.0}] do
    test "a player rallied on entry: those already there are told its lowered maximums (#{label})" do
      Application.put_env(:bezgelor_world, :player_view, range: unquote(range))
      zone = start_dungeon(true)
      enter(zone, 1, 50, {0.0, 0.0, 0.0})
      enter(zone, 2, 50, {5.0, 0.0, 0.0})
      assert_shown(zone, drain(), 1, 2, 20)
    end

    test "a player who enters later is shown a rallied one as it is (#{label})" do
      Application.put_env(:bezgelor_world, :player_view, range: unquote(range))
      zone = start_dungeon(true)
      enter(zone, 1, 50, {0.0, 0.0, 0.0})
      _ = drain()
      enter(zone, 2, 50, {5.0, 0.0, 0.0})
      assert_shown(zone, drain(), 2, 1, 20)
    end
  end

  test "a rallied player who comes back into view is shown as it is" do
    zone = start_dungeon(true)
    enter(zone, 1, 50, {0.0, 0.0, 0.0})
    enter(zone, 2, 50, {1_000.0, 0.0, 0.0})
    _ = drain()

    Instance.player_moved(zone, guid(2), {-2_995.0, 0.0, -3_000.0}, nil)
    :ok = Instance.sync_player_views(zone)
    assert_shown(zone, drain(), 1, 2, 20)
  end

  test "mentoring: the others are told the maximums as it begins and as it ends" do
    zone = start_dungeon(false)
    enter(zone, 1, 50, {0.0, 0.0, 0.0})
    enter(zone, 2, 50, {5.0, 0.0, 0.0})
    before = shown(drain(), 1, 2)

    Instance.set_mentor_level(zone, guid(2), 10)
    _ = Instance.info(zone)
    scaled = drain()
    assert_shown(zone, scaled, 1, 2, 10)
    assert shown(scaled, 1, 2).max_health < before.max_health
    assert shown(scaled, 1, 2).max_shield < before.max_shield

    Instance.set_mentor_level(zone, guid(2), nil)
    _ = Instance.info(zone)
    ended = drain()
    assert_shown(zone, ended, 1, 2, 0)

    assert Map.take(shown(ended, 1, 2), [:max_health, :max_shield]) ==
             Map.take(before, [:max_health, :max_shield])

    # The new shield comes after the capacity it is drawn against.
    assert [:capacity, :shield] =
             for({:sent, 1, op, data} <- ended, kind = shield_part(op, data), do: kind)
  end

  test "a player without a shield is created without one" do
    zone = start_dungeon(false)
    enter(zone, 1, 50, {0.0, 0.0, 0.0})
    enter(zone, 2, 50, {5.0, 0.0, 0.0}, [])
    assert %{max_shield: nil, shield: nil} = shown(drain(), 1, 2)
  end

  # -- helpers ---------------------------------------------------------------------------------------------

  # What `viewer` was sent about `subject` is what the zone holds for it: full, at the scaled maximum.
  defp assert_shown(zone, messages, viewer, subject, level) do
    state = :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
    entity = state.entities[guid(subject)]
    {shield, max_shield} = PlayerResources.shield_values(state.player_info[guid(subject)])
    assert max_shield > 0

    assert shown(messages, viewer, subject) == %{
             health: entity.health,
             max_health: entity.max_health / 1,
             shield: shield,
             max_shield: max_shield / 1,
             level: level
           }

    assert entity.health == entity.max_health
    assert shield == max_shield
  end

  # The client's picture of `subject` after `messages`: its create, then the updates in their order.
  defp shown(messages, viewer, subject) do
    guid = guid(subject)

    Enum.reduce(
      messages,
      %{health: nil, max_health: nil, shield: nil, max_shield: nil, level: nil},
      fn
        {:sent, ^viewer, :server_entity_create, <<^guid::little-32, _::binary>> = data}, _seen ->
          created(data)

        {:sent, ^viewer, :server_entity_properties_update,
         <<^guid::little-32, _, entries::binary>>},
        seen ->
          Enum.reduce(properties(entries), seen, &property/2)

        {:sent, ^viewer, :server_entity_health_update,
         <<^guid::little-32, health::little-32, _::binary>>},
        seen ->
          %{seen | health: health}

        {:sent, ^viewer, :server_entity_stat_update_integer,
         <<^guid::little-32, _::binary>> = data},
        seen ->
          stat(read_stat(data), seen)

        _, seen ->
          seen
      end
    )
  end

  # ServerEntityCreate up to its properties (a player's: no guild, no bones, 8 initial commands).
  defp created(data) do
    r = PacketReader.new(data)
    # Guid, EntityType, character id, realm.
    {_, r} = skip(r, [32, 6, 64, 14])
    {:ok, _name, r} = PacketReader.read_wide_string(r)
    # Race, class, sex, group, pets.
    {_, r} = skip(r, [5, 5, 2, 64, 8])
    {:ok, "", r} = PacketReader.read_wide_string(r)
    # Guild type, guild ids, bones, PvPFlag, Unknown4C, title, CreateFlags.
    {[_, 0, 0 | _], r} = skip(r, [4, 5, 6, 3, 8, 14, 8])
    {:ok, count, r} = PacketReader.read_bits(r, 5)

    {stats, r} =
      Enum.map_reduce(1..count, r, fn _, r ->
        {[stat, _type, value], r} = skip(r, [5, 2, 32])
        {{stat, value}, r}
      end)

    # Time, then the commands: platform, position, velocity, move, rotation, scale, state, mode.
    {[_, 8 | _], r} =
      skip(
        r,
        [32, 5, 5, 32, 5, 32, 32, 32, 1, 5, 16, 16, 16, 1, 5, 16, 16, 16, 1] ++
          [5, 32, 32, 32, 1, 5, 16, 1, 5, 32, 5, 32]
      )

    {:ok, count, r} = PacketReader.read_bits(r, 8)

    {properties, _r} =
      Enum.map_reduce(1..count, r, fn _, r ->
        {[property, _base, value], r} = skip(r, [8, 32, 32])
        <<value::float-32>> = <<value::32>>
        {{property, value}, r}
      end)

    seen = %{health: nil, max_health: nil, shield: nil, max_shield: nil, level: nil}
    seen = Enum.reduce(stats, seen, &stat/2)
    Enum.reduce(properties, seen, &property/2)
  end

  defp skip(reader, sizes) do
    Enum.map_reduce(sizes, reader, fn size, r ->
      {:ok, value, r} = PacketReader.read_bits(r, size)
      {value, r}
    end)
  end

  defp properties(entries),
    do: for(<<id, _base::little-float-32, value::little-float-32 <- entries>>, do: {id, value})

  defp property({7, value}, seen), do: %{seen | max_health: value}
  defp property({41, value}, seen), do: %{seen | max_shield: value}
  defp property(_other, seen), do: seen

  defp stat({0, value}, seen), do: %{seen | health: value}
  defp stat({11, value}, seen), do: %{seen | level: value}
  defp stat({20, value}, seen), do: %{seen | shield: value}
  defp stat(_other, seen), do: seen

  defp read_stat(data) do
    {[_guid, stat, value], _r} = skip(PacketReader.new(data), [32, 5, 32])
    {stat, value}
  end

  defp shield_part(:server_entity_properties_update, <<_::32, _, entries::binary>>),
    do: if(List.keymember?(properties(entries), 41, 0), do: :capacity)

  defp shield_part(:server_entity_stat_update_integer, data),
    do: if(match?({20, _}, read_stat(data)), do: :shield)

  defp shield_part(_opcode, _data), do: nil

  defp guid(id), do: EntityId.player(id)

  defp start_dungeon(rally?) do
    instance_id = System.unique_integer([:positive])
    instance = %{kind: :dungeon, owner: nil, difficulty: 0, rally: rally?, defeated: []}
    zone_data = %{id: @stormtalon, name: "Nameplates", instance: instance}
    {:ok, _} = InstanceSupervisor.start_instance(@stormtalon, instance_id, zone_data)
    on_exit(fn -> InstanceSupervisor.stop_instance(@stormtalon, instance_id) end)
    {@stormtalon, instance_id}
  end

  # Far from the dungeon's own spawns.
  defp enter(zone, id, level, {x, y, z}, equipped \\ [@shield_item]) do
    position = {x - 3_000.0, y, z - 3_000.0}

    entity = %Entity{
      guid: guid(id),
      type: :player,
      name: "P#{id}",
      level: level,
      position: position,
      rotation: {0.5, 0.0, 0.0}
    }

    character = %{
      id: id,
      name: "P#{id}",
      race: 1,
      class: 4,
      sex: 0,
      level: level,
      faction_id: 167,
      title: 0,
      appearance: nil,
      equipped: equipped
    }

    :ok = Instance.enter(zone, entity, character, fake_connection(id))
  end

  defp fake_connection(id) do
    test = self()
    spawn_link(fn -> relay(test, id) end)
  end

  defp relay(test, id) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, id, opcode, data})
      _ -> :ok
    end

    relay(test, id)
  end

  defp drain(acc \\ []) do
    receive do
      {:sent, _, _, _} = message -> drain([message | acc])
    after
      100 -> Enum.reverse(acc)
    end
  end
end
