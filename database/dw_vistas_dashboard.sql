-- Capa de consulta del tablero (ETL.Dashboard).
-- Une la tabla de hechos con sus dimensiones en una sola vista plana,
-- para que los indicadores se calculen sobre ella con filtros simples.
USE SistemaOpinionesAnalitica;
GO

CREATE OR ALTER VIEW dw.vw_Opiniones
AS
SELECT
    f.OpinionKey,
    f.IdOrigen,
    fu.TipoFuente,
    fu.NombreFuente,
    fu.Canal,
    c.IdCliente,
    c.Nombre      AS Cliente,
    p.IdProducto,
    p.Nombre      AS Producto,
    p.Categoria,
    t.Fecha,
    t.Anio,
    t.Trimestre,
    t.Mes,
    CONVERT(CHAR(7), t.Fecha, 120) AS Periodo, -- 'AAAA-MM', eje de los gráficos mensuales
    tf.NombreTipo AS Clasificacion,
    f.Puntaje,
    -- 1 si la opinión tiene clasificación (las de la API llegan sin clasificar)
    CASE WHEN tf.NombreTipo IN ('Positivo', 'Neutral', 'Negativo') THEN 1 ELSE 0 END AS EsClasificada,
    CASE WHEN tf.NombreTipo = 'Positivo' THEN 1 ELSE 0 END AS EsPositiva
FROM dw.Fact_Opiniones f
JOIN dw.Dim_Fuente       fu ON fu.FuenteKey       = f.FuenteKey
JOIN dw.Dim_Cliente      c  ON c.ClienteKey       = f.ClienteKey
JOIN dw.Dim_Producto     p  ON p.ProductoKey      = f.ProductoKey
JOIN dw.Dim_Tiempo       t  ON t.TiempoKey        = f.TiempoKey
JOIN dw.Dim_TipoFeedback tf ON tf.TipoFeedbackKey = f.TipoFeedbackKey;
GO

-- Indicadores clave (los mismos que muestra el tablero).
-- % de satisfacción = opiniones positivas / opiniones clasificadas.
/*
SELECT COUNT(*)                                             AS TotalOpiniones,
       COUNT(DISTINCT IdCliente)                            AS Clientes,
       COUNT(DISTINCT IdProducto)                           AS Productos,
       CAST(AVG(CAST(Puntaje AS DECIMAL(5,2))) AS DECIMAL(4,2)) AS PuntajePromedio,
       CAST(100.0 * SUM(EsPositiva) / NULLIF(SUM(EsClasificada), 0) AS DECIMAL(5,1)) AS PorcentajeSatisfaccion
FROM dw.vw_Opiniones;
*/
