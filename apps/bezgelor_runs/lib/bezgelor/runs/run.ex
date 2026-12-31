defmodule Bezgelor.Runs.Run do
  @moduledoc """
  One run: takes the notes its zone sends, turns them into the feed's events (`Bezgelor.Runs.Story`), and
  hands them to the outbox once a second as a numbered batch (docs/design/run-feed.md).

  ## When it ends

    * an instance: nobody has been in it for 5 minutes, or the zone is gone;
    * a world boss: a minute after it fell, or 5 minutes after the last hit on it, so that several
      tries are one run;
    * after 12 hours, when recording is switched off, or when the server stops.

  A run that nobody fought in never began, and nobody hears of it. If this process crashes, the run just
  stops there; clients see that it went quiet. The zone gets a new process, and with it a new run.

  ## When the outbox falls behind

  It says which batches are written. With 30 on their way this process holds on to its events, and from
  then on leaves out hits, heals, misses and health, and says `gap`.

  ## Names

  They come from the main database (`BezgelorDb.RunFeed.people/1`), once for each player and again when the
  player has another one. If it does not answer, a new player has only a class until it does.
  """

  use GenServer, restart: :temporary, shutdown: 10_000

  alias Bezgelor.Runs
  alias Bezgelor.Runs.{Directory, Outbox, Story}

  require Logger

  @second 1_000
  @minute 60_000

  # Designed (docs/design/designed-values.md, "The feed of runs").
  @most_on_the_way 30
  @most_bytes 900_000
  @empty_ms 5 * @minute
  @after_boss_ms @minute
  @boss_left_ms 5 * @minute
  @names_again_ms 10_000
  # A run that is over waits this long for the outbox.
  @goodbye_ms 5 * @minute

  @detail ~w(hit heal miss health)

  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

  @impl true
  def init(%{key: key, zone: zone, about: about, counter: counter} = arg) do
    Process.flag(:trap_exit, true)
    Logger.metadata(service: :runs)
    Process.monitor(zone)
    Process.send_after(self(), :second, @second)

    {:ok,
     %{
       key: key,
       about: about,
       counter: counter,
       # what it asks, which tests answer themselves
       people: Map.get(arg, :people, &BezgelorDb.RunFeed.people/1),
       put_run: Map.get(arg, :put_run, &BezgelorDb.RunFeed.put_run/1),
       now: Map.get(arg, :now, fn -> System.monotonic_time(:millisecond) end),
       story: Story.new(about),
       id: Ecto.UUID.generate(),
       # the next batch, how many are on their way, and the events that wait
       n: 0,
       on_the_way: 0,
       held: [],
       short?: false,
       seq: nil,
       # characters whose names could not be looked up, and when to try again
       nameless: [],
       names_at: nil,
       # who is in it as the main database was last told
       told: nil,
       tell_at: nil,
       empty_since: nil,
       over_at: nil
     }}
  end

  @impl true
  def handle_info({:notes, seq, lost, n, notes}, state) do
    Directory.taken(state.counter, n)
    lost = lost + Directory.dropped(state.counter)
    # (a bundle that never came shows in the numbers)
    gap? = lost > 0 or (state.seq != nil and seq != state.seq)
    notes = Enum.reverse(notes)
    state = state |> Map.put(:seq, seq + 1) |> look_up(Story.strangers(state.story, notes))
    story = if gap?, do: Story.gap(state.story, lost), else: state.story
    {:noreply, %{state | story: Story.tell(story, notes)}}
  end

  def handle_info({:kept, n}, state),
    do: {:noreply, flush(%{state | on_the_way: max(state.on_the_way - n, 0)})} |> goodbye()

  def handle_info(:second, state) do
    Process.send_after(self(), :second, @second)
    now = state.now.()
    state = names_again(state, now)
    state = %{state | story: Story.tick(state.story, now)} |> watch_the_door(now)

    state =
      cond do
        state.over_at != nil -> state
        not recorded?(state.about) -> state |> gap() |> finish(now)
        ends?(state, now) -> finish(state, now)
        true -> state
      end

    {:noreply, flush(state)} |> goodbye()
  end

  # A character goes by another name.
  def handle_info({:look_again, character}, state) do
    if is_map_key(state.story.people, character),
      do: {:noreply, look_up(state, [character])},
      else: {:noreply, state}
  end

  # The zone's last notes came before this.
  def handle_info({:DOWN, _, :process, _zone, reason}, state) do
    state =
      if reason in [:normal, :shutdown, :noproc] or match?({:shutdown, _}, reason),
        do: state,
        else: gap(state)

    {:noreply, state |> finish(state.now.()) |> flush()} |> goodbye()
  end

  def handle_info(_message, state), do: {:noreply, state}

  # (the server stops: the outbox does so after this process, and writes what it has)
  @impl true
  def terminate(:shutdown, state), do: state |> finish(state.now.()) |> flush()
  def terminate({:shutdown, _}, state), do: state |> finish(state.now.()) |> flush()
  def terminate(_reason, _state), do: :ok

  # -- its end ---------------------------------------------------------------------------

  defp recorded?(%{kind: :bosses}), do: Runs.world_bosses?()
  defp recorded?(_about), do: Runs.on?()

  defp ends?(%{story: story, about: about} = state, now) do
    Story.too_long?(story, now) or
      case about.kind do
        :bosses when story.boss_down != nil and story.boss_down >= story.boss_hit ->
          now - story.boss_down >= @after_boss_ms

        :bosses when story.boss_hit != nil ->
          now - story.boss_hit >= @boss_left_ms

        _ ->
          state.empty_since != nil and now - state.empty_since >= @empty_ms
      end
  end

  defp watch_the_door(state, now) do
    if Story.anybody?(state.story),
      do: %{state | empty_since: nil},
      else: %{state | empty_since: state.empty_since || now}
  end

  defp gap(state), do: %{state | story: Story.gap(state.story, nil)}

  defp finish(%{over_at: nil} = state, now) do
    Directory.done(state.key)
    %{state | story: Story.finish(state.story, now), over_at: now}
  end

  defp finish(state, _now), do: state

  defp goodbye({:noreply, %{over_at: at} = state}) when at != nil do
    cond do
      state.held == [] and state.on_the_way == 0 -> {:stop, :normal, state}
      state.now.() - at >= @goodbye_ms -> {:stop, :normal, state}
      true -> {:noreply, state}
    end
  end

  defp goodbye(answer), do: answer

  # -- who is in it ----------------------------------------------------------------------

  defp look_up(state, []), do: state

  defp look_up(state, characters) do
    # (a character the database does not know has only a class)
    people = Map.merge(Map.new(characters, &{&1, %{}}), state.people.(characters))
    everybody = Map.merge(state.story.people, people)
    leader = leader(state.about, Map.keys(everybody))

    # (somebody else may lead by now)
    changed =
      for {id, person} <- everybody,
          now = lead(person, id == leader),
          now != Map.get(state.story.people, id),
          into: %{} do
        {id, now}
      end

    %{state | story: Story.know(state.story, changed), nameless: state.nameless -- characters}
  rescue
    error -> nameless(state, characters, Exception.message(error))
  catch
    :exit, reason -> nameless(state, characters, inspect(reason, limit: 5))
  end

  defp nameless(state, characters, why) do
    if state.nameless == [],
      do: Logger.warning("[Runs] could not look up players, trying again: #{why}")

    # (whoever is known keeps the name; the feed puts the latest one into every line, Bezgelor.Runs.Feed)
    known = for id <- characters, not is_map_key(state.story.people, id), into: %{}, do: {id, %{}}

    %{
      state
      | story: Story.know(state.story, known),
        nameless: Enum.uniq(characters ++ state.nameless),
        names_at: state.now.() + @names_again_ms
    }
  end

  defp names_again(%{nameless: []} = state, _now), do: state
  defp names_again(%{names_at: at} = state, now) when now < at, do: state
  defp names_again(state, _now), do: look_up(state, state.nameless)

  defp lead(person, true), do: Map.put(person, :leader, true)
  defp lead(person, false), do: Map.delete(person, :leader)

  defp leader(about, characters) do
    case Map.get(about, :leader) do
      fun when is_function(fun, 1) -> fun.(characters)
      _ -> nil
    end
  end

  # "My runs" on the website: who was in it, once it has begun.
  defp tell_main(%{story: story} = state) do
    people =
      for id <- Story.characters(story),
          %{account_id: account} = person <- [Map.get(story.people, id)],
          do: {account, person}

    now_in = %{
      account_ids: people |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort(),
      leader: Enum.find_value(people, fn {account, p} -> if p[:leader], do: account end)
    }

    if Story.opened?(story) and state.told != now_in and
         (state.tell_at == nil or state.now.() >= state.tell_at) do
      state.put_run.(
        Map.merge(Story.facts(story), %{
          id: state.id,
          account_ids: now_in.account_ids,
          leader_account_id: now_in.leader
        })
      )

      %{state | told: now_in, tell_at: nil}
    else
      state
    end
  rescue
    error -> main_trouble(state, Exception.message(error))
  catch
    :exit, reason -> main_trouble(state, inspect(reason, limit: 5))
  end

  defp main_trouble(state, why) do
    if state.tell_at == nil,
      do: Logger.warning("[Runs] could not write down who is in a run, trying again: #{why}")

    %{state | tell_at: state.now.() + @names_again_ms}
  end

  # -- to the outbox ---------------------------------------------------------------------

  defp flush(state) do
    if Story.opened?(state.story), do: state |> tell_main() |> hand_over(), else: state
  end

  defp hand_over(state) do
    {events, story} = Story.take(state.story)
    state = %{state | story: story}

    cond do
      state.on_the_way < @most_on_the_way ->
        send_all(%{state | short?: false}, state.held ++ events)

      events == [] ->
        state

      true ->
        hold(state, events)
    end
  end

  defp hold(state, events) do
    rest = Enum.reject(events, &(&1.e in @detail))

    gap =
      if state.short? or length(rest) == length(events),
        do: [],
        else: [%{t: hd(events).t, e: "gap"}]

    %{state | held: state.held ++ gap ++ rest, short?: state.short? or gap != []}
  end

  defp send_all(state, []), do: %{state | held: []}

  defp send_all(state, events) do
    {batch, rest} = fill(events, [], 0)
    last? = state.over_at != nil and rest == [] and Story.fought?(state.story)
    Outbox.put(state.id, state.n, Enum.intersperse(batch, ","), last?)
    send_all(%{state | n: state.n + 1, on_the_way: state.on_the_way + 1}, rest)
  end

  # As many events as go into one batch.
  defp fill([event | rest] = events, batch, bytes) do
    json = Jason.encode!(event)
    bytes = bytes + byte_size(json) + 1

    if bytes > @most_bytes and batch != [],
      do: {Enum.reverse(batch), events},
      else: fill(rest, [json | batch], bytes)
  end

  defp fill([], batch, _bytes), do: {Enum.reverse(batch), []}
end
