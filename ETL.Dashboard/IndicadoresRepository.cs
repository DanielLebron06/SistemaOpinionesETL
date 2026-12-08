using System.Data;
using Microsoft.Data.SqlClient;

namespace ETL.Dashboard;

public sealed record Filtro(string? Fuente, string? Categoria, int? Anio);

public sealed record Filtros(IReadOnlyList<string> Fuentes, IReadOnlyList<string> Categorias, IReadOnlyList<int> Anios);

public sealed record Kpis(int TotalOpiniones, int Clientes, int Productos, decimal? PuntajePromedio,
    decimal? PorcentajeSatisfaccion, int Clasificadas);

public sealed record Conteo(string Nombre, int Total);

public sealed record Periodo(string Mes, int Total, decimal? PorcentajeSatisfaccion);

public sealed record GrupoSatisfaccion(string Nombre, int Total, int Positivas, int Neutrales, int Negativas,
    int SinClasificar, decimal? PorcentajeSatisfaccion, decimal? PuntajePromedio);

public sealed record Indicadores(Kpis Kpis, IReadOnlyList<Conteo> Clasificacion, IReadOnlyList<Periodo> Tendencia,
    IReadOnlyList<GrupoSatisfaccion> PorCanal, IReadOnlyList<Conteo> Puntajes,
    IReadOnlyList<GrupoSatisfaccion> PorCategoria, IReadOnlyList<GrupoSatisfaccion> TopProductos);

/// <summary>
/// Calcula los indicadores del tablero sobre la vista dw.vw_Opiniones del Data Warehouse.
/// % de satisfacción = opiniones positivas / opiniones clasificadas (las de la API llegan sin clasificar).
/// </summary>
public sealed class IndicadoresRepository(string cadenaConexion)
{
    private const string Where = """
        WHERE (@Fuente IS NULL OR NombreFuente = @Fuente)
          AND (@Categoria IS NULL OR Categoria = @Categoria)
          AND (@Anio IS NULL OR Anio = @Anio)
        """;

    // Columnas comunes para los agrupamientos (canal, categoría, producto).
    private const string ColumnasGrupo = """
        COUNT(*) AS Total,
        SUM(EsPositiva) AS Positivas,
        SUM(CASE WHEN Clasificacion = 'Neutral' THEN 1 ELSE 0 END) AS Neutrales,
        SUM(CASE WHEN Clasificacion = 'Negativo' THEN 1 ELSE 0 END) AS Negativas,
        SUM(1 - EsClasificada) AS SinClasificar,
        CAST(100.0 * SUM(EsPositiva) / NULLIF(SUM(EsClasificada), 0) AS DECIMAL(5,1)) AS Satisfaccion,
        CAST(AVG(CAST(Puntaje AS DECIMAL(5,2))) AS DECIMAL(4,2)) AS Promedio
        """;

    private static readonly string Consulta = $"""
        SELECT COUNT(*), COUNT(DISTINCT IdCliente), COUNT(DISTINCT IdProducto),
               CAST(AVG(CAST(Puntaje AS DECIMAL(5,2))) AS DECIMAL(4,2)),
               CAST(100.0 * SUM(EsPositiva) / NULLIF(SUM(EsClasificada), 0) AS DECIMAL(5,1)),
               ISNULL(SUM(EsClasificada), 0)
        FROM dw.vw_Opiniones {Where};

        SELECT Clasificacion, COUNT(*) FROM dw.vw_Opiniones {Where} GROUP BY Clasificacion;

        SELECT CONCAT(Anio, '-', RIGHT(CONCAT('0', Mes), 2)), COUNT(*),
               CAST(100.0 * SUM(EsPositiva) / NULLIF(SUM(EsClasificada), 0) AS DECIMAL(5,1))
        FROM dw.vw_Opiniones {Where} GROUP BY Anio, Mes ORDER BY Anio, Mes;

        SELECT Canal, {ColumnasGrupo} FROM dw.vw_Opiniones {Where} GROUP BY Canal ORDER BY Total DESC;

        SELECT CAST(Puntaje AS VARCHAR(2)), COUNT(*) FROM dw.vw_Opiniones {Where} AND Puntaje IS NOT NULL
        GROUP BY Puntaje ORDER BY Puntaje;

        SELECT Categoria, {ColumnasGrupo} FROM dw.vw_Opiniones {Where} GROUP BY Categoria ORDER BY Total DESC;

        SELECT TOP 10 Producto, {ColumnasGrupo} FROM dw.vw_Opiniones {Where}
        GROUP BY IdProducto, Producto ORDER BY Total DESC, Satisfaccion DESC;
        """;

    public async Task<Filtros> ObtenerFiltrosAsync(CancellationToken ct)
    {
        await using var cn = new SqlConnection(cadenaConexion);
        await cn.OpenAsync(ct);
        await using var cmd = new SqlCommand("""
            SELECT DISTINCT NombreFuente FROM dw.Dim_Fuente ORDER BY NombreFuente;
            SELECT DISTINCT Categoria FROM dw.Dim_Producto ORDER BY Categoria;
            SELECT DISTINCT Anio FROM dw.vw_Opiniones ORDER BY Anio;
            """, cn);
        await using var rd = await cmd.ExecuteReaderAsync(ct);

        var fuentes = await LeerAsync(rd, r => r.GetString(0), ct);
        await rd.NextResultAsync(ct);
        var categorias = await LeerAsync(rd, r => r.GetString(0), ct);
        await rd.NextResultAsync(ct);
        var anios = await LeerAsync(rd, r => (int)r.GetInt16(0), ct);
        return new Filtros(fuentes, categorias, anios);
    }

    public async Task<Indicadores> ObtenerIndicadoresAsync(Filtro filtro, CancellationToken ct)
    {
        await using var cn = new SqlConnection(cadenaConexion);
        await cn.OpenAsync(ct);
        await using var cmd = new SqlCommand(Consulta, cn);
        cmd.Parameters.Add("@Fuente", SqlDbType.VarChar, 50).Value = Vacio(filtro.Fuente);
        cmd.Parameters.Add("@Categoria", SqlDbType.NVarChar, 100).Value = Vacio(filtro.Categoria);
        cmd.Parameters.Add("@Anio", SqlDbType.SmallInt).Value = (object?)filtro.Anio ?? DBNull.Value;

        await using var rd = await cmd.ExecuteReaderAsync(ct);

        await rd.ReadAsync(ct);
        var kpis = new Kpis(rd.GetInt32(0), rd.GetInt32(1), rd.GetInt32(2), Decimal(rd, 3), Decimal(rd, 4), rd.GetInt32(5));

        await rd.NextResultAsync(ct);
        var clasificacion = await LeerAsync(rd, r => new Conteo(r.GetString(0), r.GetInt32(1)), ct);
        await rd.NextResultAsync(ct);
        var tendencia = await LeerAsync(rd, r => new Periodo(r.GetString(0), r.GetInt32(1), Decimal(r, 2)), ct);
        await rd.NextResultAsync(ct);
        var porCanal = await LeerAsync(rd, LeerGrupo, ct);
        await rd.NextResultAsync(ct);
        var puntajes = await LeerAsync(rd, r => new Conteo(r.GetString(0), r.GetInt32(1)), ct);
        await rd.NextResultAsync(ct);
        var porCategoria = await LeerAsync(rd, LeerGrupo, ct);
        await rd.NextResultAsync(ct);
        var topProductos = await LeerAsync(rd, LeerGrupo, ct);

        return new Indicadores(kpis, clasificacion, tendencia, porCanal, puntajes, porCategoria, topProductos);
    }

    private static GrupoSatisfaccion LeerGrupo(SqlDataReader r) => new(
        r.GetString(0), r.GetInt32(1), r.GetInt32(2), r.GetInt32(3), r.GetInt32(4), r.GetInt32(5),
        Decimal(r, 6), Decimal(r, 7));

    private static object Vacio(string? valor) =>
        string.IsNullOrWhiteSpace(valor) ? DBNull.Value : valor.Trim();

    private static decimal? Decimal(SqlDataReader r, int i) => r.IsDBNull(i) ? null : r.GetDecimal(i);

    private static async Task<List<T>> LeerAsync<T>(SqlDataReader rd, Func<SqlDataReader, T> map, CancellationToken ct)
    {
        var lista = new List<T>();
        while (await rd.ReadAsync(ct))
            lista.Add(map(rd));
        return lista;
    }
}
