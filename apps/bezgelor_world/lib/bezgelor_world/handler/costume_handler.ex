defmodule BezgelorWorld.Handler.CostumeHandler do
  @moduledoc """
  The wardrobe messages (`BezgelorWorld.Appearance.Costumes`); one module per
  message, registered in `BezgelorWorld.HandlerRegistration`:

    * `Save` - ClientCostumeSave (0x0255); a mannequin's (type 1) goes to the zone of the home
    * `Set` - ClientCostumeSet (0x0256): wear a costume (no reply; see below)
    * `Unlock` - ClientCostumeItemUnlock (0x090F)
    * `Forget` - ClientCostumeItemForget (0x038B)
  """

  alias BezgelorProtocol.Packets.World.ClientCostume
  alias BezgelorWorld.Appearance.{Costumes, Session}

  defmodule Save do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state) do
      Session.run(:client_costume_save, ClientCostume, payload, state, &save/2)
    end

    # The zone answers (`BezgelorWorld.Zone.HousingHooks`): it holds the home's mannequins.
    defp save(ctx, %{type: 1} = request) do
      BezgelorWorld.Housing.zone_request(ctx.session, {:dress_mannequin, request})
      {[], []}
    end

    defp save(ctx, request), do: Costumes.save(ctx, request)
  end

  defmodule Unlock do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state) do
      Session.run(:client_costume_item_unlock, ClientCostume, payload, state, fn ctx, %{location: l, bag_index: i} ->
        Costumes.unlock_item(ctx, l, i)
      end)
    end
  end

  defmodule Forget do
    @moduledoc false
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state) do
      Session.run(:client_costume_item_forget, ClientCostume, payload, state, fn ctx, %{item2_id: id} ->
        Costumes.forget_item(ctx, id)
      end)
    end
  end

  defmodule Set do
    @moduledoc """
    ClientCostumeSet: the client switches costume itself and starts its 15 s
    timer before it asks, and expects no answer (NexusForever sends none). The
    change is stored and everyone sees it; a refused request is only logged and
    leaves the stored costume as it was. The time of the last accepted change
    is kept in the session.
    """
    @behaviour BezgelorProtocol.Handler

    @impl true
    def handle(payload, state) do
      session = state.session_data

      with {:ok, %{index: index}} <- ClientCostume.read(:client_costume_set, payload),
           true <- Map.get(session, :in_world, false) and is_integer(session[:character_id]) do
        ctx = Session.ctx(state)
        now = System.monotonic_time(:millisecond)

        case Costumes.wear(ctx, index, session[:costume_changed_at], now) do
          {:ok, effects} ->
            state = put_in(state.session_data[:costume_changed_at], now)
            Session.finish(state, [], effects)

          {:error, _reason} ->
            {:ok, state}
        end
      else
        _ -> {:ok, state}
      end
    end
  end
end
