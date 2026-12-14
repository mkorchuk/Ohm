namespace OhmHelper.Core;

/// <summary>Asks the operating system to shut down. Must never force apps closed.</summary>
public interface IShutdownInitiator
{
    /// <summary>Starts a shutdown, or throws <see cref="ShutdownFailedException"/>.</summary>
    void Shutdown();
}

public sealed class ShutdownFailedException(string message) : Exception(message);

/// <summary>Remembers whether a real shutdown was started, so repeat requests don't start another.</summary>
public sealed class ShutdownGate(IShutdownInitiator initiator)
{
    private readonly Lock _lock = new();

    public bool IsPending { get; private set; }

    public enum Outcome { Started, AlreadyPending }

    /// <summary>Runs the initiator once. If it throws, nothing is pending and a later request may retry.</summary>
    public Outcome Request()
    {
        lock (_lock)
        {
            if (IsPending) return Outcome.AlreadyPending;
            initiator.Shutdown();
            IsPending = true;
            return Outcome.Started;
        }
    }
}
