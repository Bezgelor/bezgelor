defmodule BezgelorWorld.BossWire do
  @moduledoc """
  What the over-the-wire boss fights share (`test/e2e/boss_abilities_*_session_test.exs`): a group of
  clients stands at a boss, one of them pulls it, and every client's packets are read for a while; then
  the casts, the hits and the units that came are read back from the bytes the clients received.

  * `casts/2`: ServerSpellStart of a set of casters, decoded (`spell4_id`, `caster_id`, `telegraphs`).
  * `hits/2`: the damage a client was shown from a caster in the set: `{caster, target, spell4, amount}`.
  * `strikes/2`: the same with the deflect entries (type 17, amount 0): the hits that landed and the ones avoided.
  * `attack_until_hit/5`: a client attacks until it is shown a hit; after a deflected attack it attacks again.
  * `created/1`: the creature ids of the units a client was shown (ServerEntityCreate of a creature).

  The fights run at the data's own timings (an ability's `first_ms` and `every_ms`); nothing is sped up. The
  group's health is raised by `GroupRun.instance_zone/3`, so a fight that is watched and not won does not wipe it.
  """
  import ExUnit.Assertions

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{GroupRun, TestClient}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @doc "Everyone walks to a point `d` metres from `position`, each at their own angle (ClientEntityCommand)."
  def gather(clients, {x, y, z}, d \\ 8.0) do
    n = length(clients)

    clients
    |> Enum.with_index()
    |> Enum.map(fn {c, i} ->
      a = 2 * :math.pi() * i / max(n, 1)
      GroupRun.move(c, {x + d * :math.cos(a), y, z + d * :math.sin(a)})
    end)
  end

  @doc """
  Read every client's packets for `ms`, a little from each in turn (so none falls far behind). Returns
  `{clients, packets}`: `packets` is a list per client, in arrival order, and the inboxes are left empty.
  """
  def watch(clients, ms, done? \\ fn _ -> false end) do
    deadline = System.monotonic_time(:millisecond) + ms
    loop(clients, Enum.map(clients, fn _ -> [] end), deadline, done?)
  end

  @doc """
  `watch/2` until every client has seen `caster` start each of `ids`, or `max_ms` (the abilities' first timers
  carry jitter, and a cast that finds the boss busy waits). The caller still asserts.
  """
  def watch_for(clients, caster, ids, max_ms, tail_ms \\ 3_500) do
    {clients, seen} =
      watch(clients, max_ms, fn per_client ->
        Enum.all?(per_client, fn packets -> List.wrap(ids) -- cast_ids(packets, caster) == [] end)
      end)

    # (the last cast's hits land when it executes: its cast time later)
    {clients, more} = watch(clients, tail_ms)
    {clients, Enum.zip_with(seen, more, &(&1 ++ &2))}
  end

  defp loop(clients, acc, deadline, done?) do
    {clients, acc} =
      clients
      |> Enum.zip(acc)
      |> Enum.map(fn {c, got} ->
        {c, inbox} = TestClient.collect(c, 100)
        {TestClient.clear(c), got ++ inbox}
      end)
      |> Enum.unzip()

    if System.monotonic_time(:millisecond) < deadline and not done?.(acc),
      do: loop(clients, acc, deadline, done?),
      else: {clients, acc}
  end

  @doc "ServerSpellStart of `casters` (a guid or a list; `:any` for every caster) in `packets`."
  def casts(packets, casters \\ :any) do
    for {:server_spell_start, bin} <- packets,
        start = SpellPacketDecode.start(bin),
        casters == :any or start.caster_id in List.wrap(casters),
        do: start
  end

  @doc "The Spell4 ids `casters` started in `packets`."
  def cast_ids(packets, casters \\ :any),
    do: packets |> casts(casters) |> Enum.map(& &1.spell4_id) |> Enum.uniq()

  @doc """
  The hits in `packets` whose caster is in `casters` (`:any`: all), wherever the client reads them: with the cast
  (ServerSpellGo), at the impact or as a tick (ServerSpellEffectResultAnnounce), or in a ServerCombatLog entry.
  """
  def hits(packets, casters \\ :any) do
    shown = SpellPacketDecode.go_hits(packets) ++ SpellPacketDecode.announced_hits(packets) ++ logged_hits(packets)

    for {caster, _target, _spell, _amount} = hit <- shown,
        casters == :any or caster in List.wrap(casters),
        do: hit
  end

  @doc "The hits of `packets`' ServerCombatLog damage entries (type 3), as `{caster, target, spell4, amount}`."
  def logged_hits(packets),
    do: for({:server_combat_log, bin} <- packets, hit = damage(bin), hit != nil, do: hit)

  @doc """
  `hits/2` and the ServerCombatLog deflect entries (type 17) of `casters`, as `{caster, target, spell4, 0}`.
  A player deflects some of the hits aimed at them (5% at base: PlayerProperties, property 101), and the entry
  of a hit avoided is a deflect: an ability that strikes a single player is sometimes seen only as one.
  """
  def strikes(packets, casters \\ :any) do
    deflects =
      for {:server_combat_log, bin} <- packets,
          {caster, _target, _spell, _amount} = hit <- [deflect(bin)],
          casters == :any or caster in List.wrap(casters),
          do: hit

    hits(packets, casters) ++ deflects
  end

  @doc """
  Attack `target` as `attacker` until the client is shown a hit on it. `attack` sends the n-th attack (from 1).

  Each unit deflects 5% of the attacks on it at base, and an attack avoided is shown as a deflect entry and not as
  a hit. So after a deflect the client attacks again, 2 s after the last attack, as a player does. By then the target
  fights back, so one of these later attacks may be refused (ServerSpellCastResult, for example during a stun): it is
  repeated too. The first attack must not be refused, and an attack the client gets no answer to is never repeated:
  those are the failures this waits for. Nor is a fourth deflect without a hit taken for bad luck: at 5% each, four
  in a row are 6 in a million.
  """
  def attack_until_hit(client, attacker, target, timeout, attack) do
    deadline = System.monotonic_time(:millisecond) + timeout
    send_attack(client, {attacker, target}, deadline, attack, 1)
  end

  defp send_attack(client, pair, deadline, attack, n) do
    before = answers(client, pair)
    await_hit(attack.(client, n), pair, deadline, attack, {n, before, System.monotonic_time(:millisecond)})
  end

  defp await_hit(client, {_, target} = pair, deadline, attack, {n, before, sent} = last) do
    now = System.monotonic_time(:millisecond)
    {deflected, refused} = answers(client, pair)

    cond do
      Enum.any?(hits(client.inbox), &match?({_, ^target, _, _}, &1)) ->
        client

      now > deadline or deflected >= 4 ->
        flunk("the client was shown no hit on #{target} (attacks: #{n}, deflected: #{deflected}, refused: #{refused})")

      now - sent >= 2_000 and again?(before, {deflected, refused}) ->
        send_attack(client, pair, deadline, attack, n + 1)

      true ->
        {client, _} = TestClient.collect(client, 250)
        await_hit(client, pair, deadline, attack, last)
    end
  end

  # The last attack was deflected, or it was refused after an earlier one was deflected.
  defp again?({deflected, refused}, {deflected_now, refused_now}),
    do: deflected_now > deflected or (deflected > 0 and refused_now > refused)

  # How many attacks of `attacker` on `target` the client was shown as deflected, and how many casts as refused.
  defp answers(client, {attacker, target}) do
    {Enum.count(strikes(client.inbox, attacker), &match?({_, ^target, _, 0}, &1)),
     Enum.count(client.inbox, &match?({:server_spell_cast_result, _}, &1))}
  end

  # A CombatLogDamage entry: six uint32 amounts (the first the damage after mitigation), 14 bits of flags and
  # types, then the cast data (caster, target, Spell4).
  defp damage(bin) do
    r = PacketReader.new(bin)

    with {:ok, 3, r} <- PacketReader.read_bits(r, 6),
         {:ok, amount, r} <- PacketReader.read_uint32(r),
         {:ok, r} <- skip_uint32(r, 5),
         {:ok, _flags, r} <- PacketReader.read_bits(r, 14),
         {:ok, caster, r} <- PacketReader.read_uint32(r),
         {:ok, target, r} <- PacketReader.read_uint32(r),
         {:ok, spell4, _} <- PacketReader.read_bits(r, 18) do
      {caster, target, spell4, amount}
    else
      _ -> nil
    end
  end

  # A CombatLogDeflect entry: the multi-hit bit, then the cast data (caster, target, Spell4).
  defp deflect(bin) do
    r = PacketReader.new(bin)

    with {:ok, 17, r} <- PacketReader.read_bits(r, 6),
         {:ok, _multi_hit, r} <- PacketReader.read_bits(r, 1),
         {:ok, caster, r} <- PacketReader.read_uint32(r),
         {:ok, target, r} <- PacketReader.read_uint32(r),
         {:ok, spell4, _} <- PacketReader.read_bits(r, 18) do
      {caster, target, spell4, 0}
    else
      _ -> nil
    end
  end

  defp skip_uint32(r, 0), do: {:ok, r}

  defp skip_uint32(r, n) do
    case PacketReader.read_uint32(r) do
      {:ok, _, r} -> skip_uint32(r, n - 1)
      error -> error
    end
  end

  @doc "The creature ids of the creatures a client was shown in `packets` (ServerEntityCreate)."
  def created(packets) do
    for {:server_entity_create, bin} <- packets,
        id <- [creature_id(bin)],
        is_integer(id) and id > 0,
        do: id
  end

  defp creature_id(bin) do
    SpellPacketDecode.entity_create(bin).creature_id
  rescue
    _ -> nil
  catch
    _, _ -> nil
  end

  @doc "The script state of the encounter script that runs on `guid` (its name matches `name`)."
  def state_of(zone, guid, name) do
    script = Enum.find(Instance.scripts(zone, :list), &(&1.owner == guid and &1.name =~ name))

    assert script,
           "no #{name} script on #{guid}: #{inspect(Enum.map(Instance.scripts(zone, :list), &{&1.owner, &1.name}))}"

    {:ok, state} = Instance.scripts(zone, {:state, script.id})
    state
  end

  @doc "The Spell4 ids of the encounter's abilities active in `phase` (all, with `nil`), for the creature id."
  def abilities(creature_id, phase \\ nil) do
    [{_module, spec}] =
      BezgelorWorld.Script.Registry.lookup(:creature, creature_id)
      |> Enum.filter(fn {_m, args} -> is_map(args) and Map.has_key?(args, :abilities) end)

    for a <- spec.abilities,
        is_integer(a.spell4_id),
        phase == nil or a.phases == nil or phase in a.phases,
        do: a.spell4_id
  end

  @doc "The encounter's auto-attack Spell4 ids (its `auto_attack` list; none when it swings with its own)."
  def autos(creature_id) do
    [{_module, spec}] =
      BezgelorWorld.Script.Registry.lookup(:creature, creature_id)
      |> Enum.filter(fn {_m, args} -> is_map(args) and Map.has_key?(args, :abilities) end)

    if is_list(spec.auto_attack), do: spec.auto_attack, else: []
  end

  @doc "Every client saw `caster` (a guid, a list, or `:any`) start each of `ids` (ServerSpellStart)."
  def assert_cast(packets_per_client, caster, ids, what) do
    for {packets, i} <- Enum.with_index(packets_per_client, 1) do
      seen = cast_ids(packets, caster)
      missing = List.wrap(ids) -- seen

      assert missing == [],
             "#{what}: client #{i} did not see #{inspect(missing)} started (saw #{inspect(seen)})\n" <>
               summary(packets_per_client)
    end

    :ok
  end

  @doc """
  Every client saw damage from `casters` land on one of `targets` (`hits/2`), other than with the
  Spell4 ids in `except` (a boss's auto-attacks). A hit the player deflected counts (`strikes/2`): it landed.
  Returns the Spell4 ids that hurt.
  """
  def assert_hurt(packets_per_client, casters, targets, what, except \\ []) do
    for {packets, i} <- Enum.with_index(packets_per_client, 1), reduce: [] do
      acc ->
        hurt =
          for {_c, t, s, _a} <- strikes(packets, casters), t in targets, s not in except, do: s

        assert hurt != [],
               "#{what}: client #{i} saw no damage on the group (other than #{inspect(except)})\n" <>
                 summary(packets_per_client)

        Enum.uniq(acc ++ hurt)
    end
  end

  @doc "Every client was shown a unit of each creature id in `ids` (ServerEntityCreate)."
  def assert_created(packets_per_client, ids, what) do
    for {packets, i} <- Enum.with_index(packets_per_client, 1) do
      seen = created(packets)
      missing = Enum.reject(List.wrap(ids), &(&1 in seen))

      assert missing == [],
             "#{what}: client #{i} was not shown #{inspect(missing)} (shown #{inspect(Enum.uniq(seen))})"
    end

    :ok
  end

  @doc """
  The group stands around the boss, one client pulls it with the GM damage command (`pct` of its health, the
  only damage it takes), and every client is read for `ms`: `{clients, packets_per_client}`. With `for:` the
  reading ends `tail:` ms (3,500) after every client has seen those casts (`watch_for/5`).
  """
  def pull_and_watch([leader | members], guid, position, ms, opts \\ []) do
    [leader | members] = gather([leader | members], position, Keyword.get(opts, :distance, 8.0))
    leader = GroupRun.damage(leader, guid, Keyword.get(opts, :pct, 1))

    case Keyword.get(opts, :for) do
      nil -> watch([leader | members], ms)
      ids -> watch_for([leader | members], guid, ids, ms, Keyword.get(opts, :tail, 3_500))
    end
  end

  @doc "The players' unit ids (guids) of `players`."
  def guids(players), do: for(p <- players, do: BezgelorCore.EntityId.player(p.character.id))

  @doc """
  One line per client, for a failure message: the casts it saw (`{caster, spell4}`) and its damage and deflect
  entries (`strikes/2`).
  """
  def summary(packets_per_client) do
    packets_per_client
    |> Enum.with_index(1)
    |> Enum.map_join("\n", fn {packets, i} ->
      starts = packets |> casts() |> Enum.map(&{&1.caster_id, &1.spell4_id}) |> Enum.frequencies()

      hits =
        packets |> strikes() |> Enum.map(fn {c, _t, s, _a} -> {c, s} end) |> Enum.frequencies()

      "client #{i}: starts #{inspect(starts)} hits #{inspect(hits)}"
    end)
  end
end
