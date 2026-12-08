// Tablero de opiniones: pide los indicadores a /api/indicadores y los dibuja con Chart.js.
const COLOR = {
  serie: '#257de0',
  Positivo: '#257de0',
  Neutral: '#b0b0b0',
  Negativo: '#ec4647',
  'Sin clasificar': '#e3e3e3',
  texto: '#666666',
  rejilla: '#e7e7e7',
  eje: '#c2c2c2'
};
const ORDEN_CLASIFICACION = ['Positivo', 'Neutral', 'Negativo', 'Sin clasificar'];

Chart.defaults.font.family = 'system-ui, -apple-system, "Segoe UI", sans-serif';
Chart.defaults.font.size = 12;
Chart.defaults.color = COLOR.texto;
Chart.defaults.plugins.legend.labels.boxWidth = 12;
Chart.defaults.plugins.legend.labels.boxHeight = 12;
Chart.defaults.plugins.tooltip.mode = 'index';
Chart.defaults.plugins.tooltip.intersect = false;

const numero = new Intl.NumberFormat('es-DO');
const graficos = {};

// Escribe el valor al final de cada barra (solo en gráficos de una serie).
const etiquetasBarras = {
  id: 'etiquetasBarras',
  afterDatasetsDraw(chart, _args, opciones) {
    if (!opciones?.activo) return;
    const { ctx } = chart;
    const horizontal = chart.options.indexAxis === 'y';
    ctx.save();
    ctx.fillStyle = '#191919';
    ctx.font = '12px system-ui, sans-serif';
    chart.getDatasetMeta(0).data.forEach((barra, i) => {
      const valor = chart.data.datasets[0].data[i];
      if (valor == null) return;
      const texto = opciones.formato ? opciones.formato(valor, i) : numero.format(valor);
      if (horizontal) {
        ctx.textAlign = 'left'; ctx.textBaseline = 'middle';
        ctx.fillText(texto, barra.x + 6, barra.y);
      } else {
        ctx.textAlign = 'center'; ctx.textBaseline = 'bottom';
        ctx.fillText(texto, barra.x, barra.y - 4);
      }
    });
    ctx.restore();
  }
};
Chart.register(etiquetasBarras);

function ejes({ horizontal = false, apilado = false, maximo } = {}) {
  const valor = { beginAtZero: true, stacked: apilado, max: maximo, grid: { color: COLOR.rejilla }, border: { display: false } };
  const categoria = { stacked: apilado, grid: { display: false }, border: { color: COLOR.eje } };
  return horizontal ? { x: valor, y: categoria } : { x: categoria, y: valor };
}

function dibujar(id, config) {
  graficos[id]?.destroy();
  graficos[id] = new Chart(document.getElementById(id), config);
}

function barra(color) {
  return { backgroundColor: color, borderRadius: 4, borderSkipped: 'start', maxBarThickness: 36 };
}

// Barras apiladas positivo / neutral / negativo / sin clasificar por grupo.
function apiladoClasificacion(id, grupos) {
  const campos = { Positivo: 'positivas', Neutral: 'neutrales', Negativo: 'negativas', 'Sin clasificar': 'sinClasificar' };
  dibujar(id, {
    type: 'bar',
    data: {
      labels: grupos.map(g => g.nombre),
      datasets: ORDEN_CLASIFICACION
        .filter(c => grupos.some(g => g[campos[c]] > 0))
        .map(c => ({
          label: c,
          data: grupos.map(g => g[campos[c]]),
          backgroundColor: COLOR[c],
          borderColor: '#ffffff',
          borderWidth: { left: 0, right: 2, top: 0, bottom: 0 },
          maxBarThickness: 28
        }))
    },
    options: {
      indexAxis: 'y',
      maintainAspectRatio: false,
      scales: ejes({ horizontal: true, apilado: true }),
      plugins: { legend: { position: 'bottom' } }
    }
  });
}

function pintar(d) {
  const k = d.kpis;
  document.getElementById('kpi-total').textContent = numero.format(k.totalOpiniones);
  document.getElementById('kpi-satisfaccion').textContent = k.porcentajeSatisfaccion == null ? '–' : `${k.porcentajeSatisfaccion.toFixed(1)}%`;
  document.getElementById('kpi-clasificadas').textContent = `sobre ${numero.format(k.clasificadas)} opiniones clasificadas`;
  document.getElementById('kpi-puntaje').textContent = k.puntajePromedio == null ? '–' : k.puntajePromedio.toFixed(2);
  document.getElementById('kpi-clientes').textContent = numero.format(k.clientes);
  document.getElementById('kpi-productos').textContent = numero.format(k.productos);

  // Clasificación: barra horizontal con conteo y porcentaje del total.
  const clasif = ORDEN_CLASIFICACION
    .map(n => d.clasificacion.find(c => c.nombre === n))
    .filter(Boolean);
  dibujar('g-clasificacion', {
    type: 'bar',
    data: {
      labels: clasif.map(c => c.nombre),
      datasets: [{ label: 'Opiniones', data: clasif.map(c => c.total), ...barra(clasif.map(c => COLOR[c.nombre])) }]
    },
    options: {
      indexAxis: 'y',
      maintainAspectRatio: false,
      layout: { padding: { right: 70 } },
      scales: ejes({ horizontal: true }),
      plugins: {
        legend: { display: false },
        etiquetasBarras: {
          activo: true,
          formato: v => `${numero.format(v)} (${(100 * v / k.totalOpiniones).toFixed(1)}%)`
        }
      }
    }
  });

  apiladoClasificacion('g-canal', d.porCanal);

  dibujar('g-mes', {
    type: 'bar',
    data: {
      labels: d.tendencia.map(p => p.mes),
      datasets: [{ label: 'Opiniones', data: d.tendencia.map(p => p.total), ...barra(COLOR.serie) }]
    },
    options: {
      maintainAspectRatio: false,
      scales: ejes(),
      plugins: { legend: { display: false }, etiquetasBarras: { activo: true } }
    }
  });

  dibujar('g-tendencia', {
    type: 'line',
    data: {
      labels: d.tendencia.map(p => p.mes),
      datasets: [{
        label: '% de satisfacción',
        data: d.tendencia.map(p => p.porcentajeSatisfaccion),
        borderColor: COLOR.serie,
        backgroundColor: COLOR.serie,
        borderWidth: 2,
        pointRadius: 4,
        pointHoverRadius: 6,
        pointBorderColor: '#ffffff',
        pointBorderWidth: 2,
        tension: 0
      }]
    },
    options: {
      maintainAspectRatio: false,
      scales: ejes({ maximo: 100 }),
      plugins: {
        legend: { display: false },
        tooltip: { callbacks: { label: c => ` ${c.parsed.y}% de satisfacción` } }
      }
    }
  });

  apiladoClasificacion('g-categoria', d.porCategoria);

  dibujar('g-cat-satisfaccion', {
    type: 'bar',
    data: {
      labels: d.porCategoria.map(g => g.nombre),
      datasets: [{ label: '% de satisfacción', data: d.porCategoria.map(g => g.porcentajeSatisfaccion), ...barra(COLOR.serie) }]
    },
    options: {
      maintainAspectRatio: false,
      scales: ejes({ maximo: 100 }),
      plugins: { legend: { display: false }, etiquetasBarras: { activo: true, formato: v => `${v.toFixed(1)}%` } }
    }
  });

  dibujar('g-puntaje', {
    type: 'bar',
    data: {
      labels: d.puntajes.map(p => `${p.nombre} ★`),
      datasets: [{ label: 'Opiniones', data: d.puntajes.map(p => p.total), ...barra(COLOR.serie) }]
    },
    options: {
      maintainAspectRatio: false,
      scales: ejes(),
      plugins: { legend: { display: false }, etiquetasBarras: { activo: true } }
    }
  });

  document.getElementById('t-productos').innerHTML = d.topProductos.map(p => `
    <tr>
      <td>${escapar(p.nombre)}</td>
      <td>${p.total}</td>
      <td>${p.positivas}</td>
      <td>${p.negativas}</td>
      <td>${p.porcentajeSatisfaccion == null ? '–' : p.porcentajeSatisfaccion.toFixed(1) + '%'}</td>
      <td>${p.puntajePromedio == null ? '–' : p.puntajePromedio.toFixed(2)}</td>
    </tr>`).join('');
}

function escapar(texto) {
  return String(texto).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

async function cargarIndicadores() {
  const parametros = new URLSearchParams(new FormData(document.getElementById('filtros')));
  for (const [clave, valor] of [...parametros]) if (!valor) parametros.delete(clave);
  const respuesta = await fetch(`/api/indicadores?${parametros}`);
  pintar(await respuesta.json());
}

async function iniciar() {
  const f = await (await fetch('/api/filtros')).json();
  const form = document.getElementById('filtros');
  const llenar = (nombre, valores) => valores.forEach(v => form.elements[nombre].add(new Option(v, v)));
  llenar('fuente', f.fuentes);
  llenar('categoria', f.categorias);
  llenar('anio', f.anios);
  // Permite abrir el tablero ya filtrado, por ejemplo /?fuente=EncuestasInternas&anio=2025
  new URLSearchParams(location.search).forEach((valor, clave) => {
    if (form.elements[clave]) form.elements[clave].value = valor;
  });
  form.addEventListener('change', cargarIndicadores);
  await cargarIndicadores();
}

iniciar();
