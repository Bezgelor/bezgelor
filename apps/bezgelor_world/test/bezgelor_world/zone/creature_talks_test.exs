defmodule BezgelorWorld.Zone.CreatureTalksTest do
  @moduledoc """
  Two people who stand facing each other gesture in turns (`BezgelorWorld.Zone.CreatureTalks`). Ticked on a simulated clock.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, AmbientEmotes}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{Creatures, CreatureTalks}

  # Gestures of ours: talk, laugh, no, point, wave, shrug and yes, every 8 s.
  @trader 40_585
  # Holds a pickaxe and gestures every 45 s.
  @miner 16_687
  # Two of Elderoot Refuge who stand 1.8 m apart: a physician (ours) and a settler (recorded).
  @everstar_grove 990
  @physician 28_761
  @settler 45_770
  @home {1000.0, 0.0, 1000.0}
  @start 1_000_000
  @opening [75, 122, 124]
  @answering [116, 117, 118]
  # It looks along +x, or along -x.
  @east -:math.pi() / 2
  @west :math.pi() / 2

  # Somebody of kind `id` who stands `east` m east of home and looks along `yaw`.
  defp person(cs, east, yaw, id \\ @trader) do
    {x, y, z} = @home
    at = {x + east, y, z}
    {{:ok, guid}, cs} = Creatures.spawn(cs, 1, at)

    cs =
      Creatures.update(cs, guid, fn c ->
        entity = %{c.entity | creature_id: id, position: at, rotation: {yaw, 0.0, 0.0}}
        %{c | entity: entity, ai: %{AI.new(at) | wander_enabled: false}}
      end)

    {cs, guid}
  end

  defp two(opts \\ []) do
    {cs, a} = person(Creatures.new(1), 0.0, @east)
    {cs, b} = person(cs, opts[:apart] || 2.0, opts[:yaw] || @west, opts[:id] || @trader)
    {cs, a, b}
  end

  defp partners(cs) do
    for %{talk: %{with: other}} = c <- Creatures.list(CreatureTalks.mark(cs)),
        into: %{},
        do: {c.entity.guid, other}
  end

  # A client `metres` from home that has the creatures `guids`; it tells this process what it gets.
  defp viewer(guids, metres \\ 5.0) do
    test = self()
    pid = spawn_link(fn -> relay(test) end)
    for guid <- guids, do: CreatureViewers.add(guid, pid)
    on_exit(fn -> CreatureViewers.remove_all(pid) end)
    {x, y, z} = @home

    {pid,
     %{
       position: {x, y, z + metres},
       hit_radius: 1.0,
       faction: 166,
       alive?: true,
       level: 50,
       connection: pid,
       stealthed?: true
     }}
  end

  defp relay(test) do
    receive do
      {:"$gen_cast", {:send_packet, :server_emote, data}} ->
        {:ok, emote, reader} = data |> PacketReader.new() |> PacketReader.read_bits(14)
        {:ok, _seed, reader} = PacketReader.read_uint32(reader)
        {:ok, guid, _reader} = PacketReader.read_uint32(reader)
        send(test, {:emote, self(), guid, emote})

      {:sync, from} ->
        send(from, {:synced, self()})

      _other ->
        :ok
    end

    relay(test)
  end

  # `{second, pid, guid, emote}` of all gestures the clients were shown in the seconds `from..to`.
  defp watch(cs, viewers, seconds) do
    players = viewers |> Enum.with_index(1) |> Map.new(fn {{_pid, p}, i} -> {9_000 + i, p} end)

    {cs, got} =
      Enum.reduce(seconds, {cs, []}, fn n, {cs, got} ->
        {cs, _casts} = Creatures.tick(cs, players, @start + n * 1000, idle: true)

        for {pid, _} <- viewers do
          send(pid, {:sync, self()})
          assert_receive {:synced, ^pid}, 5_000
        end

        {cs, got ++ mail(n)}
      end)

    {cs, got}
  end

  defp mail(n) do
    receive do
      {:emote, pid, guid, emote} -> [{n, pid, guid, emote} | mail(n)]
    after
      0 -> []
    end
  end

  # Ticks until somebody opens an exchange: `{cs, second, who, the other}`.
  defp opened(cs, viewers, {a, b}, n \\ 1) do
    case watch(cs, viewers, n..n) do
      {cs, [{^n, _pid, who, _emote} | _]} -> {cs, n, who, if(who == a, do: b, else: a)}
      {cs, []} when n < 60 -> opened(cs, viewers, {a, b}, n + 1)
    end
  end

  test "one gestures, the other answers 3 s later, and either may begin" do
    {cs, a, b} = two()
    {_cs, got} = cs |> CreatureTalks.mark() |> watch([viewer([a, b])], 1..600)
    exchanges = Enum.chunk_every(got, 2, 2, :discard)

    for [{asked, _, one, opens}, {answered, _, other, answers}] <- exchanges do
      assert Enum.sort([one, other]) == Enum.sort([a, b])
      assert answered - asked == 3
      refute opens in @answering
      refute answers in @opening
    end

    # Both begin now and then, and each gestures as often as alone: every 75 to 125 % of 8 s, up to a second later.
    assert exchanges |> Enum.map(fn [{_, _, one, _} | _] -> one end) |> Enum.uniq() |> length() ==
             2

    assert length(exchanges) in floor(590 / 11)..ceil(600 / 6)
  end

  test "without a talk each keeps its own time" do
    {cs, a, b} = two(yaw: @east)
    {_cs, got} = cs |> CreatureTalks.mark() |> watch([viewer([a, b])], 1..600)
    seconds = for {n, _, ^a, _} <- got, do: n
    answers = for {n, _, ^b, _} <- got, (n - 3) in seconds, do: n
    assert length(answers) < length(for({_, _, ^b, _} <- got, do: b))
  end

  test "who is drawn into something else gets no answer, and the other goes on alone until it is free" do
    {cs, a, b} = two()
    viewers = [viewer([a, b])]
    {cs, n, who, other} = cs |> CreatureTalks.mark() |> opened(viewers, {a, b})

    # The one who began has something to do before the answer comes, for 40 s.
    busy = @start + (n + 40) * 1000
    cs = Creatures.update(cs, who, &Map.put(&1, :casting_until, busy))
    {cs, []} = watch(cs, viewers, (n + 1)..(n + 4))
    {cs, got} = watch(cs, viewers, (n + 5)..(n + 39))
    assert length(got) >= 2
    assert Enum.all?(got, &match?({_, _, ^other, _}, &1))

    {_cs, got} = watch(cs, viewers, (n + 60)..(n + 120))

    assert [{asked, _, one, _}, {answered, _, two, _} | _] =
             Enum.drop_while(got, &alone?(&1, got))

    assert one != two and answered - asked == 3
  end

  # Nobody answers this one 3 s later.
  defp alone?({n, _, guid, _}, got),
    do: not Enum.any?(got, fn {m, _, other, _} -> m == n + 3 and other != guid end)

  test "one who died gets no answer" do
    {cs, a, b} = two()
    viewers = [viewer([a, b])]
    {cs, n, who, _other} = cs |> CreatureTalks.mark() |> opened(viewers, {a, b})
    cs = Creatures.update(cs, who, &%{&1 | ai: AI.set_dead(&1.ai)})
    assert {_cs, []} = watch(cs, viewers, (n + 1)..(n + 4))
  end

  test "a player who doesn't have one of the two is shown no answer to it, and the others are" do
    {cs, a, b} = two()
    {both, _} = sees_both = viewer([a, b])
    {one, _} = sees_one = viewer([b])
    {_cs, got} = cs |> CreatureTalks.mark() |> watch([sees_both, sees_one], 1..600)

    all = for {n, ^both, guid, emote} <- got, do: {n, guid, emote}
    seen = for {n, ^one, guid, emote} <- got, do: {n, guid, emote}
    begun = for [{_, ^b, _} = opens, _answer] <- Enum.chunk_every(all, 2, 2, :discard), do: opens
    assert begun != []
    assert Enum.reject(seen, &(&1 in begun)) in [[], [List.last(all)]]
    assert Enum.all?(begun, &(&1 in seen))
  end

  test "who talks: near, level, face to face, of a like pace, standing" do
    {cs, a, b} = two()
    assert partners(cs) == %{a => b, b => a}

    for opts <- [[apart: 6.6], [yaw: @east], [yaw: @west + 0.8], [id: @miner]] do
      {cs, _a, _b} = two(opts)
      assert partners(cs) == %{}, inspect(opts)
    end

    for change <- [
          &put_in(&1.entity.position, {1002.0, 2.5, 1000.0}),
          &put_in(&1.ai.patrol_enabled, true),
          &put_in(&1.ai.state, :dead),
          &Map.put(&1, :wander, %{}),
          &Map.put(&1, :spar_partner, 1),
          &Map.put(&1, :script_flags, %{ambient_emotes: true})
        ] do
      assert partners(Creatures.update(cs, b, change)) == %{}
    end
  end

  test "of three the two nearest talk" do
    {cs, a} = person(Creatures.new(1), 0.0, @east)
    {cs, b} = person(cs, 3.0, @west)
    {cs, c} = person(cs, 5.0, @west)
    assert partners(cs) == %{a => b, b => a}
    refute Map.has_key?(partners(cs), c)
  end

  test "people of Elderoot Refuge talk, and everybody is in one talk at most" do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@everstar_grove))
    cs = CreatureTalks.mark(cs)
    talks = for %{talk: talk} = c <- Creatures.list(cs), into: %{}, do: {c.entity.guid, {c, talk}}
    ids = fn guid -> elem(talks[guid], 0).entity.creature_id end

    for {guid, {c, %{with: other, gap: gap}}} <- talks do
      assert {_, %{with: ^guid, gap: ^gap}} = talks[other]

      assert gap ==
               div(
                 BezgelorData.AmbientEmotes.get(c.entity.creature_id).gap_ms +
                   BezgelorData.AmbientEmotes.get(ids.(other)).gap_ms,
                 2
               )
    end

    assert Enum.any?(talks, fn {guid, {_, %{with: other}}} ->
             {ids.(guid), ids.(other)} == {@physician, @settler}
           end)

    # Recorded gestures stay as they were recorded.
    {_, talk} =
      Enum.find_value(talks, fn {_, {c, t}} -> c.entity.creature_id == @physician && {c, t} end)

    refute talk.ours?
    entry = BezgelorData.AmbientEmotes.get(@settler)
    assert CreatureTalks.part(entry, talk, :answers) == entry
    assert AmbientEmotes.talks?(entry)
  end
end
