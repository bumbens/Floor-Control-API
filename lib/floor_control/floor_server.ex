defmodule FloorControl.FloorServer do
  use GenServer

  # Default time (ms) after which the floor is auto-released (bonus feature).
  # Configurable via `config :floor_control, :floor_timeout_ms` (used by tests).
  @default_floor_timeout_ms 30_000

  # --- Client API ---

  # Starts a new FloorServer process for one specific group, registered under `name`
  def start_link(name) do
    GenServer.start_link(__MODULE__, nil, name: name)
  end

  # Tells DynamicSupervisor how to start this process and not restart it on crash.
  def child_spec(group_id) do
    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, [{:via, Registry, {FloorRegistry, group_id}}]},
      restart: :temporary,
      shutdown: 5000
    }
  end

  # Returns the process for a given group_id, creating it on demand if it doesn't exist yet.
  def ensure_started(group_id) do
    case Registry.lookup(FloorRegistry, group_id) do
      [] ->
        case DynamicSupervisor.start_child(
               FloorSupervisor,
               {__MODULE__, group_id}
             ) do
          {:ok, pid} ->
            {:ok, pid}

          {:error, {:already_started, pid}} ->
            # Reuse the process if another request won the race
            {:ok, pid}
        end

      [{pid, _}] ->
        {:ok, pid}
    end
  end

  # Obtains the floor for a given user and priority
  def obtain(server, user_id, priority) do
    GenServer.call(server, {:obtain, user_id, priority})
  end

  # Releases the floor for a given user
  def release(server, user_id) do
    GenServer.call(server, {:release, user_id})
  end

  # Gets the current holder of the floor
  @spec get_holder(atom() | pid() | {atom(), any()} | {:via, atom(), any()}) :: any()
  def get_holder(server) do
    GenServer.call(server, :get_holder)
  end

  def get_history(server) do
    GenServer.call(server, :get_history)
  end

  # --- Server callbacks ---

  @impl true
  def init(_) do
    {:ok, %{holder: nil, priority: 0, history: [], timeout_token: nil}}
  end

  # Obtain, case 1: floor is currently free -> the requester always gets it.
  @impl true
  def handle_call({:obtain, user_id, priority}, _from, %{holder: nil} = state)
      when is_integer(priority) do
    {:reply, :ok, grant_floor(state, user_id, priority)}
  end

  # Obtain, case 2: floor is held, but the requester is the current holder -> renew it
  @impl true
  def handle_call({:obtain, user_id, priority}, _from, %{holder: user_id} = state)
      when is_integer(priority) do
    {:reply, :ok, grant_floor(state, user_id, priority)}
  end

  # Obtain, case 3: floor is held, but the new priority is higher than the
  # current holder's -> the requester takes the floor.

  @impl true
  def handle_call({:obtain, user_id, priority}, _from, %{priority: current} = state)
      when is_integer(priority) and priority > current do
    {:reply, :ok, grant_floor(state, user_id, priority)}
  end

  # Obtain, case 4 (catch-all): floor is held and the new priority is not
  # high enough -> deny the request, state stays unchanged.
  @impl true
  def handle_call({:obtain, _user_id, _priority}, _from, state) do
    {:reply, {:error, :conflict, state.holder}, state}
  end

  # Release, case 1: the requesting user matches the current holder -> release succeeds.
  @impl true
  def handle_call({:release, user_id}, _from, %{holder: user_id} = state) do
    {:reply, :ok, %{state | holder: nil, priority: 0, timeout_token: nil}}
  end

  # Release, case 2 (catch-all): the requesting user does not hold the floor -> forbidden.
  @impl true
  def handle_call({:release, _user_id}, _from, state) do
    {:reply, {:error, :forbidden, state.holder}, state}
  end

  # Read-only: return the current holder/priority without changing state.
  @impl true
  def handle_call(:get_holder, _from, state) do
    {:reply, state, state}
  end

  @impl true
  def handle_call(:get_history, _from, state) do
    {:reply, state.history, state}
  end

  # Handle timeout messages: the token identifies the exact grant the timer was
  # scheduled for. It only matches if that grant is still the active one, so a
  # stale timer (from a grant that was since released or preempted) can never
  # release the floor for a later grant - even by the same user.
  @impl true
  def handle_info({:timeout, token}, %{timeout_token: token} = state) do
    {:noreply, %{state | holder: nil, priority: 0, timeout_token: nil}}
  end

  # Stale timeout from a previous grant -> ignore it.
  @impl true
  def handle_info({:timeout, _token}, state) do
    {:noreply, state}
  end

  # --- Helpers ---

  # Gives the floor to `user_id`, records the grant in the history, and schedules
  # the auto-release timeout for this specific grant (bonus feature).
  defp grant_floor(state, user_id, priority) do
    event = %{user_id: user_id, priority: priority, obtained_at: DateTime.utc_now()}
    token = make_ref()
    timeout_ms = Application.get_env(:floor_control, :floor_timeout_ms, @default_floor_timeout_ms)
    Process.send_after(self(), {:timeout, token}, timeout_ms)

    %{
      holder: user_id,
      priority: priority,
      history: [event | state.history],
      timeout_token: token
    }
  end
end
