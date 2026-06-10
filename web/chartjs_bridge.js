(function () {
  const CHART_JS_SCRIPT_ID = 'chartjs-cdn-loader';
  const CHART_JS_SRC = 'https://cdn.jsdelivr.net/npm/chart.js';

  function ensureChartJsLoaded() {
    return new Promise((resolve, reject) => {
      if (typeof window.Chart !== 'undefined') {
        resolve();
        return;
      }

      const existing = document.getElementById(CHART_JS_SCRIPT_ID);
      if (existing) {
        existing.addEventListener('load', () => resolve(), { once: true });
        existing.addEventListener('error', () => reject(new Error('Failed to load Chart.js')), {
          once: true,
        });
        return;
      }

      const script = document.createElement('script');
      script.id = CHART_JS_SCRIPT_ID;
      script.src = CHART_JS_SRC;
      script.defer = true;
      script.onload = () => resolve();
      script.onerror = () => reject(new Error('Failed to load Chart.js'));
      document.head.appendChild(script);
    });
  }

  window.mustStartrackRenderChart = async function mustStartrackRenderChart(config) {
    const {
      canvasId,
      labels,
      values,
      title,
      colorHex,
    } = config || {};

    if (!canvasId) return;
    const canvas = document.getElementById(canvasId);
    if (!canvas) return;

    try {
      await ensureChartJsLoaded();
    } catch (_) {
      return;
    }

    const existing = canvas._msChartInstance;
    if (existing) {
      existing.destroy();
    }

    const ctx = canvas.getContext('2d');
    if (!ctx || typeof window.Chart === 'undefined') return;

    const chart = new window.Chart(ctx, {
      type: 'bar',
      data: {
        labels: Array.isArray(labels) ? labels : [],
        datasets: [
          {
            label: title || 'Value',
            data: Array.isArray(values) ? values : [],
            borderWidth: 1,
            borderRadius: 6,
            backgroundColor: colorHex || '#1152D4',
            borderColor: colorHex || '#1152D4',
          },
        ],
      },
      options: {
        responsive: true,
        maintainAspectRatio: false,
        layout: {
          padding: {
            top: 8,
            right: 12,
            bottom: 18,
            left: 6,
          },
        },
        animation: {
          duration: 550,
          easing: 'easeOutQuart',
        },
        plugins: {
          legend: { display: false },
          tooltip: {
            callbacks: {
              title(items) {
                const item = items && items[0];
                return item ? item.label : '';
              },
            },
          },
        },
        scales: {
          x: {
            grid: {
              drawTicks: false,
            },
            ticks: {
              maxRotation: 28,
              minRotation: 0,
              autoSkip: true,
              padding: 10,
              font: { size: 10 },
              callback(value) {
                const label = this.getLabelForValue(value);
                if (typeof label !== 'string') return label;
                return label.length > 18 ? `${label.slice(0, 16)}...` : label;
              },
            },
          },
          y: {
            beginAtZero: true,
            grid: {
              color: 'rgba(15, 23, 42, 0.08)',
            },
            ticks: {
              font: { size: 10 },
              padding: 8,
            },
          },
        },
      },
    });

    canvas._msChartInstance = chart;
  };

  window.mustStartrackRenderGraph = function mustStartrackRenderGraph(config) {
    const {
      canvasId,
      nodes,
      edges,
      title,
    } = config || {};

    if (!canvasId) return;
    const canvas = document.getElementById(canvasId);
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    const dpr = window.devicePixelRatio || 1;
    const rect = canvas.getBoundingClientRect();
    const width = Math.max(320, rect.width || canvas.clientWidth || 720);
    const height = Math.max(220, rect.height || canvas.clientHeight || 300);
    canvas.width = Math.floor(width * dpr);
    canvas.height = Math.floor(height * dpr);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, width, height);

    const safeNodes = Array.isArray(nodes) ? nodes.slice(0, 42) : [];
    const safeEdges = Array.isArray(edges) ? edges.slice(0, 96) : [];
    if (!safeNodes.length) {
      ctx.fillStyle = '#64748B';
      ctx.font = '12px sans-serif';
      ctx.fillText('No graph data available yet.', 16, 32);
      return;
    }

    const nodeById = new Map();
    safeNodes.forEach((node, i) => {
      const angle = (Math.PI * 2 * i) / Math.max(1, safeNodes.length);
      const ring = 0.34 + ((i % 3) * 0.09);
      const x = width * 0.5 + Math.cos(angle) * width * ring;
      const y = height * 0.52 + Math.sin(angle) * height * ring;
      nodeById.set(node.id, {
        ...node,
        x: Math.min(width - 42, Math.max(42, x)),
        y: Math.min(height - 42, Math.max(42, y)),
        vx: 0,
        vy: 0,
      });
    });

    const center = safeNodes.find((n) => n.type === 'current');
    if (center && nodeById.has(center.id)) {
      const n = nodeById.get(center.id);
      n.x = width * 0.5;
      n.y = height * 0.52;
    }

    for (let step = 0; step < 170; step += 1) {
      const values = Array.from(nodeById.values());
      for (let i = 0; i < values.length; i += 1) {
        for (let j = i + 1; j < values.length; j += 1) {
          const a = values[i];
          const b = values[j];
          const dx = a.x - b.x;
          const dy = a.y - b.y;
          const distSq = Math.max(64, dx * dx + dy * dy);
          const force = 900 / distSq;
          const dist = Math.sqrt(distSq);
          const fx = (dx / dist) * force;
          const fy = (dy / dist) * force;
          a.vx += fx;
          a.vy += fy;
          b.vx -= fx;
          b.vy -= fy;
        }
      }

      safeEdges.forEach((edge) => {
        const a = nodeById.get(edge.from);
        const b = nodeById.get(edge.to);
        if (!a || !b) return;
        const dx = b.x - a.x;
        const dy = b.y - a.y;
        const dist = Math.max(1, Math.sqrt(dx * dx + dy * dy));
        const desired = edge.kind === 'skill' ? 92 : 138;
        const strength = 0.012 + (Math.max(0.05, edge.weight || 0.1) * 0.018);
        const delta = (dist - desired) * strength;
        const fx = (dx / dist) * delta;
        const fy = (dy / dist) * delta;
        a.vx += fx;
        a.vy += fy;
        b.vx -= fx;
        b.vy -= fy;
      });

      nodeById.forEach((n) => {
        if (n.type === 'current') {
          n.x += (width * 0.5 - n.x) * 0.08;
          n.y += (height * 0.52 - n.y) * 0.08;
        }
        n.vx *= 0.78;
        n.vy *= 0.78;
        n.x = Math.min(width - 32, Math.max(32, n.x + n.vx));
        n.y = Math.min(height - 28, Math.max(32, n.y + n.vy));
      });
    }

    const colors = {
      current: '#0D1B8F',
      collaborator: '#15803D',
      skill: '#B8860B',
      cluster: '#7C3AED',
    };

    ctx.fillStyle = '#0F172A';
    ctx.font = '700 12px sans-serif';
    ctx.fillText(title || 'Skill graph', 14, 18);

    safeEdges.forEach((edge) => {
      const a = nodeById.get(edge.from);
      const b = nodeById.get(edge.to);
      if (!a || !b) return;
      const w = Math.max(0.08, Math.min(1, edge.weight || 0.1));
      ctx.beginPath();
      ctx.moveTo(a.x, a.y);
      ctx.lineTo(b.x, b.y);
      ctx.lineWidth = edge.kind === 'transitive' ? 1.8 + (w * 2.2) : 0.8 + (w * 1.6);
      ctx.strokeStyle = edge.kind === 'transitive'
        ? `rgba(21, 128, 61, ${0.22 + w * 0.45})`
        : edge.kind === 'skill'
          ? `rgba(184, 134, 11, ${0.18 + w * 0.35})`
          : `rgba(13, 27, 143, ${0.16 + w * 0.34})`;
      if (edge.kind === 'transitive') {
        ctx.setLineDash([6, 5]);
      }
      ctx.stroke();
      ctx.setLineDash([]);
    });

    nodeById.forEach((node) => {
      const color = colors[node.type] || '#334155';
      const weight = Math.max(0.2, Math.min(1, node.weight || 0.5));
      const radius = node.type === 'current'
        ? 18
        : node.type === 'collaborator'
          ? 12 + (weight * 6)
          : 8 + (weight * 3);
      ctx.beginPath();
      ctx.arc(node.x, node.y, radius, 0, Math.PI * 2);
      ctx.fillStyle = color;
      ctx.fill();
      ctx.lineWidth = 2;
      ctx.strokeStyle = 'rgba(255,255,255,0.92)';
      ctx.stroke();

      const label = String(node.label || '').trim();
      if (!label) return;
      const shortLabel = label.length > 18 ? `${label.slice(0, 16)}...` : label;
      ctx.font = node.type === 'current' ? '700 11px sans-serif' : '600 10px sans-serif';
      const textWidth = ctx.measureText(shortLabel).width;
      const tx = Math.min(width - textWidth - 8, Math.max(8, node.x - textWidth / 2));
      const ty = Math.min(height - 8, node.y + radius + 13);
      ctx.fillStyle = 'rgba(255,255,255,0.90)';
      ctx.fillRect(tx - 3, ty - 10, textWidth + 6, 13);
      ctx.fillStyle = '#0F172A';
      ctx.fillText(shortLabel, tx, ty);
    });

    const legend = [
      ['Selected student', colors.current],
      ['Recommended student', colors.collaborator],
      ['Skill vertex', colors.skill],
      ['Transitive edge', '#15803D'],
    ];
    let lx = 14;
    const ly = height - 12;
    ctx.font = '10px sans-serif';
    legend.forEach(([label, color]) => {
      ctx.fillStyle = color;
      ctx.beginPath();
      ctx.arc(lx + 5, ly - 3, 5, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = '#334155';
      ctx.fillText(label, lx + 14, ly);
      lx += ctx.measureText(label).width + 36;
    });
  };
})();
