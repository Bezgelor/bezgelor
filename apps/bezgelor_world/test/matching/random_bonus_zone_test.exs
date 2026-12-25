defmodule BezgelorWorld.Matching.RandomBonusZoneTest do
  @moduledoc """
  A dungeon the group finder started tells it when its event is over, in a real zone
  (`BezgelorWorld.ScriptCase`): the match finishes, and a random run pays the bonus the Content
  Finder shows (GitHub #2585). Protogames Academy, the Sanctuary of the Swordmaiden, Skullcano and
  Ultimate Protogames never did, so a random run of them paid nothing.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Matching.{Manager, Match}

  alias BezgelorWorld.Scripts.{
    ProtogamesAcademy,
    RuinsOfKelVoreth,
    SanctuaryOfTheSwordmaiden,
    Skullcano,
    StormtalonsLair,
    UltimateProtogames
  }

  @cid 7_701

  # {map script, its public event, a MatchingGameMap of the dungeon}
  @dungeons [
    {StormtalonsLair, 145, 10},
    {RuinsOfKelVoreth, 161, 11},
    {SanctuaryOfTheSwordmaiden, 166, 12},
    {Skullcano, 148, 8},
    {ProtogamesAcademy, 667, 70},
    {UltimateProtogames, 594, 126}
  ]

  # The zone is the instance of a running match of `map_id` whose one member queued for a random one.
  defp random_match(zone, map_id, level) do
    member = %{cid: @cid, name: "Scripted", level: level, class: 1, faction: 167, roles: 1}
    entry = %{members: [member], random?: true, prime_level: 0, leader: @cid}

    :sys.replace_state(Manager, fn %{core: core} = state ->
      match = Match.new(core, %{map_id: map_id}, [entry], 0)
      members = Map.new(match.members, fn {cid, m} -> {cid, %{m | in_instance: true}} end)

      %{
        state
        | core: Match.put(core, %{match | status: :in_progress, instance: zone, members: members})
      }
    end)

    on_exit(fn ->
      :sys.replace_state(Manager, fn %{core: core} = state ->
        %{
          state
          | core: %{
              core
              | matches: Map.reject(core.matches, fn {_, m} -> m.instance == zone end),
                char_match: Map.delete(core.char_match, @cid)
            }
        }
      end)
    end)
  end

  defp dungeon_zone(module, event) do
    zone =
      start_zone(
        scripts: [{:map, :all, module, nil}],
        instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[event] end, 3_000),
           "event #{event} did not start: #{inspect(script_errors(zone), limit: 4)}"

    zone
  end

  # The experience of a ServerExperienceGained without the Signature share.
  defp experience(data) do
    {:ok, total, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, _rest, r} = PacketReader.read_uint32(r)
    {:ok, signature, _} = PacketReader.read_uint32(r)
    total - signature
  end

  defp await_experience(amount, seen \\ []) do
    receive do
      {:sent, :server_experience_gained, data, _verdict} ->
        gained = experience(data)
        gained == amount or await_experience(amount, [gained | seen])

      {:sent, _, _, _} ->
        await_experience(amount, seen)
    after
      5_000 -> flunk("no #{amount} experience; got #{inspect(Enum.reverse(seen))}")
    end
  end

  for {module, event, map_id} <- @dungeons do
    test "#{inspect(module)}: the end of its event finishes the group finder's match" do
      zone = dungeon_zone(unquote(module), unquote(event))
      enter(zone, connection(), id: @cid, health: 100_000_000, character: %{level: 50})
      random_match(zone, unquote(map_id), 50)

      assert :ok = activity(zone, {:stop, unquote(event), :success})

      assert eventually(fn -> Match.of_instance(Manager.state(), zone).status == :finished end, 5_000),
             "the group finder was not told: #{inspect(actions(zone), limit: 10)}"

      assert Match.of_instance(Manager.state(), zone).result == :success
      assert script_errors(zone) == []
    end
  end

  test "a character who queued at level 20 gets the 25,000 experience shown then, a level higher by the end" do
    zone = dungeon_zone(ProtogamesAcademy, 667)
    enter(zone, connection(), id: @cid, health: 100_000_000, character: %{level: 21})
    random_match(zone, 70, 20)

    assert :ok = activity(zone, {:stop, 667, :success})
    assert await_experience(25_000)
  end
end
