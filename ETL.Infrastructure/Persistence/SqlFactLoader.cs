using System.Data;
using ETL.Application.Abstractions;
using ETL.Infrastructure.Options;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace ETL.Infrastructure.Persistence;

/// <summary>
/// Carga dw.Fact_Opiniones a partir de stg.Opiniones mediante el procedimiento dw.CargarHechos.
/// El procedimiento descarta duplicados y filas sin dimensión válida, y solo inserta o actualiza
/// las opiniones nuevas o modificadas.
/// </summary>
public sealed class SqlFactLoader(
    IConfiguration configuracion,
    IOptions<StagingOptions> opciones,
    ILogger<SqlFactLoader> logger) : IFactLoader
{
    public async Task CargarAsync(CancellationToken cancellationToken)
    {
        var staging = opciones.Value;
        var cadenaConexion = configuracion.GetConnectionString(staging.ConnectionStringName)
            ?? throw new InvalidOperationException($"Falta la conexión '{staging.ConnectionStringName}'.");

        await using var conexion = new SqlConnection(cadenaConexion);
        await conexion.OpenAsync(cancellationToken);
        logger.LogInformation("Iniciando carga de hechos (Fact_Opiniones) en {BaseDatos}.", conexion.Database);

        await using var comando = new SqlCommand("dw.CargarHechos", conexion)
        {
            CommandType = CommandType.StoredProcedure,
            CommandTimeout = staging.TimeoutSegundos
        };
        await using var lector = await comando.ExecuteReaderAsync(cancellationToken);
        if (!await lector.ReadAsync(cancellationToken))
            throw new InvalidOperationException("dw.CargarHechos no devolvió el resumen de la ejecución.");

        logger.LogInformation(
            "Ejecución {Ejecucion} | Staging: {Staging} | Duplicadas: {Duplicadas} | Rechazadas: {Rechazadas} | Sin cambios: {SinCambios} | Insertadas: {Insertadas} | Actualizadas: {Actualizadas} | Total Fact_Opiniones: {Total}",
            lector.GetInt64(0), lector.GetInt32(1), lector.GetInt32(2), lector.GetInt32(3),
            lector.GetInt32(4), lector.GetInt32(5), lector.GetInt32(6), lector.GetInt32(7));

        if (lector.GetInt32(3) > 0)
            logger.LogWarning("Hay opiniones rechazadas. Consulte dw.RechazosCargaHechos para ver el motivo.");

        logger.LogInformation("Carga de hechos completada.");
    }
}
