namespace ETL.Application.Abstractions;

public interface IFactLoader
{
    Task CargarAsync(CancellationToken cancellationToken);
}
