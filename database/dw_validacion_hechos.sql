USE SistemaOpinionesAnalitica;
GO
SET NOCOUNT ON;

-- 1. Bitácora de las cargas de hechos.
SELECT IdEjecucion, FilasStaging, Duplicadas, Rechazadas, SinCambios, Insertadas, Actualizadas, TotalFact,
       DATEDIFF_BIG(millisecond, InicioUtc, FinUtc) AS DuracionMs
FROM dw.ControlCargaHechos
ORDER BY IdEjecucion;

-- 2. Opiniones en staging contra filas cargadas en Fact_Opiniones, por fuente.
SELECT s.TipoFuente, s.NombreFuente, s.Staging, COALESCE(h.Hechos, 0) AS Hechos
FROM (SELECT TipoFuente, NombreFuente, COUNT(*) AS Staging FROM stg.Opiniones GROUP BY TipoFuente, NombreFuente) AS s
LEFT JOIN (SELECT f.TipoFuente, f.NombreFuente, COUNT(*) AS Hechos
           FROM dw.Fact_Opiniones AS h JOIN dw.Dim_Fuente AS f ON f.FuenteKey = h.FuenteKey
           GROUP BY f.TipoFuente, f.NombreFuente) AS h
    ON h.TipoFuente = s.TipoFuente AND h.NombreFuente = s.NombreFuente
ORDER BY s.TipoFuente;

-- 3. Integridad: duplicados por clave de negocio y claves sin dimensión (deben ser 0).
SELECT
    (SELECT COUNT(*) FROM (SELECT FuenteKey, IdOrigen FROM dw.Fact_Opiniones
                           GROUP BY FuenteKey, IdOrigen HAVING COUNT(*) > 1) AS d) AS Duplicados,
    (SELECT COUNT(*) FROM dw.Fact_Opiniones AS h
     WHERE NOT EXISTS (SELECT 1 FROM dw.Dim_Cliente WHERE ClienteKey = h.ClienteKey)
        OR NOT EXISTS (SELECT 1 FROM dw.Dim_Producto WHERE ProductoKey = h.ProductoKey)
        OR NOT EXISTS (SELECT 1 FROM dw.Dim_Tiempo WHERE TiempoKey = h.TiempoKey)
        OR NOT EXISTS (SELECT 1 FROM dw.Dim_TipoFeedback WHERE TipoFeedbackKey = h.TipoFeedbackKey)) AS Huerfanos,
    (SELECT COUNT(*) FROM dw.Fact_Opiniones WHERE ClienteKey = 0) AS ClienteNoIdentificado;

-- 4. Muestra de la tabla de hechos.
SELECT TOP (5) OpinionKey, FuenteKey, IdOrigen, ClienteKey, ProductoKey, TiempoKey, TipoFeedbackKey, Puntaje
FROM dw.Fact_Opiniones
ORDER BY OpinionKey;

-- 5. Consulta analítica: opiniones y puntaje promedio por tipo de feedback.
SELECT tf.NombreTipo, COUNT(*) AS Opiniones, CAST(AVG(CAST(h.Puntaje AS DECIMAL(4, 2))) AS DECIMAL(4, 2)) AS PuntajePromedio
FROM dw.Fact_Opiniones AS h
JOIN dw.Dim_TipoFeedback AS tf ON tf.TipoFeedbackKey = h.TipoFeedbackKey
GROUP BY tf.NombreTipo
ORDER BY tf.NombreTipo;

-- 6. Consulta analítica: opiniones por trimestre y fuente.
SELECT t.Anio, t.Trimestre, f.NombreFuente, COUNT(*) AS Opiniones
FROM dw.Fact_Opiniones AS h
JOIN dw.Dim_Tiempo AS t ON t.TiempoKey = h.TiempoKey
JOIN dw.Dim_Fuente AS f ON f.FuenteKey = h.FuenteKey
GROUP BY t.Anio, t.Trimestre, f.NombreFuente
ORDER BY t.Anio, t.Trimestre, f.NombreFuente;
