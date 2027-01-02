/* Antigravity-inspired interactive physics & micro-motion engine (zero dependencies).
 * Features:
 * 1. Real-time 60fps cursor-reactive particle capsule field (Hero + Final CTA).
 * 2. Layered 3D spatial parallax for the floating Hero phone stage & cards.
 * 3. Magnetic pill CTA buttons with spring return.
 * 4. Subtle cursor spotlight tracking on interactive cards & stages.
 * 5. Scroll progress hairline & progressive intersection reveals (no-JS safe).
 * Fully respects prefers-reduced-motion: reduce and pauses off-screen canvases. */
(() => {
  const root = document.documentElement;
  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)');
  const finePointer = window.matchMedia('(hover: hover) and (pointer: fine)');

  // 仅在启用动效时标记 ag-ready，确保无 JS 或减少动效环境下内容立即可见。
  if (!reducedMotion.matches) root.classList.add('ag-ready');

  /* ---------- 1. 顶部阅读进度条 ---------- */
  const progressBar = document.getElementById('agScrollProgress');
  function paintProgress() {
    if (!progressBar) return;
    const max = Math.max(1, root.scrollHeight - window.innerHeight);
    const ratio = Math.min(1, Math.max(0, window.scrollY / max));
    progressBar.style.transform = `scaleX(${ratio.toFixed(4)})`;
  }
  paintProgress();
  window.addEventListener('scroll', paintProgress, { passive: true });
  window.addEventListener('resize', paintProgress, { passive: true });

  /* ---------- 2. 失重入场交错显现（IntersectionObserver） ---------- */
  const revealNodes = [...document.querySelectorAll('[data-ag-reveal]')];
  if (revealNodes.length) {
    if (reducedMotion.matches || !('IntersectionObserver' in window)) {
      revealNodes.forEach(el => el.classList.add('is-visible'));
    } else {
      const revealObserver = new IntersectionObserver(entries => {
        entries.forEach(entry => {
          if (!entry.isIntersecting) return;
          entry.target.classList.add('is-visible');
          revealObserver.unobserve(entry.target);
        });
      }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
      revealNodes.forEach(el => {
        const rect = el.getBoundingClientRect();
        if (rect.top < window.innerHeight * 0.92) el.classList.add('is-visible');
        else revealObserver.observe(el);
      });
    }
  }

  /* ---------- 3. Antigravity 实时物理微粒力场 Canvas ---------- */
  function mountParticleField(canvas, options) {
    const ctx = canvas.getContext('2d');
    if (!ctx) return;
    const host = canvas.parentElement;
    if (!host) return;

    const palette = options.palette;
    const isMobile = () => window.innerWidth <= 720;
    let width = 0, height = 0, dpr = 1;
    let particles = [];
    let rafId = 0;
    let visible = true;
    let time = 0;
    const pointer = { x: -9999, y: -9999, vx: 0, vy: 0, active: false, smoothX: -9999, smoothY: -9999 };
    const ripples = [];

    function seedParticles() {
      const count = isMobile() ? options.mobileCount : options.desktopCount;
      particles = [];
      const cx = width * options.centerX;
      const cy = height * options.centerY;
      const rx = width * options.spreadX;
      const ry = height * options.spreadY;

      for (let i = 0; i < count; i++) {
        // 混合轨道环布点与稀疏全画布散点，形成 Antigravity 标志性的空间环带感，同时避开左侧主标题区
        const orbital = i < count * 0.72;
        let bx, by, baseAngle;
        if (orbital) {
          const theta = (i / (count * 0.72)) * Math.PI * 2 + (Math.random() - 0.5) * 0.35;
          const ring = 0.42 + Math.random() * 0.72;
          bx = cx + Math.cos(theta) * rx * ring + (Math.random() - 0.5) * 44;
          by = cy + Math.sin(theta) * ry * ring + (Math.random() - 0.5) * 36;
          baseAngle = theta + Math.PI * 0.5;
        } else {
          bx = Math.random() * width;
          by = Math.random() * height;
          baseAngle = Math.random() * Math.PI * 2;
        }
        const depth = 0.45 + Math.random() * 0.85;
        const kind = Math.random() < 0.74 ? 'capsule' : 'dot';
        const color = palette[i % palette.length];
        particles.push({
          bx, by,
          x: bx, y: by,
          vx: 0, vy: 0,
          angle: baseAngle,
          baseAngle,
          depth,
          kind,
          len: kind === 'capsule' ? (4.5 + Math.random() * 6.5) * depth : (1.5 + Math.random() * 1.4) * depth,
          thick: (1.2 + Math.random() * 0.9) * depth,
          phase: Math.random() * Math.PI * 2,
          orbitSpeed: (0.28 + Math.random() * 0.45) * (Math.random() < 0.5 ? 1 : -1),
          driftAmp: 5 + Math.random() * 11,
          color,
          baseAlpha: (options.dark ? 0.22 : 0.24) + depth * (options.dark ? 0.30 : 0.34),
          energy: 0,
        });
      }
    }

    function resize() {
      const rect = host.getBoundingClientRect();
      width = Math.max(1, Math.round(rect.width));
      height = Math.max(1, Math.round(rect.height));
      dpr = Math.min(window.devicePixelRatio || 1, 2);
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
      canvas.style.width = `${width}px`;
      canvas.style.height = `${height}px`;
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      seedParticles();
      drawFrame(0);
    }

    function drawFrame(step) {
      time += step;
      ctx.clearRect(0, 0, width, height);

      if (pointer.active) {
        pointer.smoothX += (pointer.x - pointer.smoothX) * 0.22;
        pointer.smoothY += (pointer.y - pointer.smoothY) * 0.22;
        // 跟随指针的极淡 Antigravity 空间气场光晕
        const aura = ctx.createRadialGradient(pointer.smoothX, pointer.smoothY, 0, pointer.smoothX, pointer.smoothY, 170);
        if (options.dark) {
          aura.addColorStop(0, 'rgba(94, 234, 212, 0.10)');
          aura.addColorStop(0.55, 'rgba(96, 165, 250, 0.05)');
          aura.addColorStop(1, 'rgba(0, 0, 0, 0)');
        } else {
          aura.addColorStop(0, 'rgba(8, 120, 106, 0.065)');
          aura.addColorStop(0.55, 'rgba(37, 99, 235, 0.035)');
          aura.addColorStop(1, 'rgba(255, 255, 255, 0)');
        }
        ctx.fillStyle = aura;
        ctx.beginPath();
        ctx.arc(pointer.smoothX, pointer.smoothY, 170, 0, Math.PI * 2);
        ctx.fill();
      }

      // 更新点击扩散波纹
      for (let i = ripples.length - 1; i >= 0; i--) {
        const r = ripples[i];
        r.radius += 11;
        r.strength *= 0.94;
        if (r.strength < 0.04 || r.radius > Math.max(width, height)) ripples.splice(i, 1);
      }

      const repelRadius = isMobile() ? 110 : 185;
      const repelRadiusSq = repelRadius * repelRadius;

      for (let i = 0; i < particles.length; i++) {
        const p = particles[i];
        const targetX = p.bx + Math.cos(time * p.orbitSpeed + p.phase) * p.driftAmp;
        const targetY = p.by + Math.sin(time * p.orbitSpeed * 0.85 + p.phase) * p.driftAmp * 0.82;

        if (step > 0) {
          // 弹簧回归力
          p.vx += (targetX - p.x) * 0.042;
          p.vy += (targetY - p.y) * 0.042;

          // 鼠标反重力斥力 + 轻度切向漩涡，复刻 Antigravity 光标微粒环
          if (pointer.active) {
            const dx = p.x - pointer.smoothX;
            const dy = p.y - pointer.smoothY;
            const distSq = dx * dx + dy * dy;
            if (distSq > 0.01 && distSq < repelRadiusSq) {
              const dist = Math.sqrt(distSq);
              const falloff = 1 - dist / repelRadius;
              const force = falloff * falloff * 2.45 * p.depth;
              const nx = dx / dist;
              const ny = dy / dist;
              // 径向推开 + 轻微顺时针切向流线
              p.vx += (nx * 0.86 - ny * 0.34) * force + pointer.vx * 0.055 * falloff;
              p.vy += (ny * 0.86 + nx * 0.34) * force + pointer.vy * 0.055 * falloff;
              p.energy = Math.min(1, p.energy + falloff * 0.32);
            }
          }

          // 点击扩散波纹脉冲
          for (let j = 0; j < ripples.length; j++) {
            const r = ripples[j];
            const dx = p.x - r.x;
            const dy = p.y - r.y;
            const dist = Math.sqrt(dx * dx + dy * dy) || 1;
            const band = Math.abs(dist - r.radius);
            if (band < 68) {
              const push = (1 - band / 68) * r.strength * 3.8 * p.depth;
              p.vx += (dx / dist) * push;
              p.vy += (dy / dist) * push;
              p.energy = Math.min(1, p.energy + 0.4);
            }
          }

          p.vx *= 0.87;
          p.vy *= 0.87;
          p.x += p.vx;
          p.y += p.vy;
          p.energy *= 0.93;

          const speed = Math.hypot(p.vx, p.vy);
          const desiredAngle = speed > 0.35 ? Math.atan2(p.vy, p.vx) : p.baseAngle + Math.sin(time * 0.6 + p.phase) * 0.25;
          let diff = desiredAngle - p.angle;
          while (diff > Math.PI) diff -= Math.PI * 2;
          while (diff < -Math.PI) diff += Math.PI * 2;
          p.angle += diff * 0.14;
        }

        // 文案保护衰减：桌面避让左侧标题区，手机避让上半区主文案，确保文字 100% 清晰
        let textGuard = 1;
        if (options.protectLeft && width > 820) {
          const leftZone = width * 0.44;
          if (p.x < leftZone) {
            textGuard = 0.24 + 0.76 * Math.pow(Math.max(0, p.x / leftZone), 1.6);
          }
        } else if (options.protectLeft && width <= 820) {
          const topZone = height * 0.46;
          if (p.y < topZone) {
            textGuard = 0.34;
          }
        }

        const alpha = Math.min(0.95, (p.baseAlpha + p.energy * 0.42) * textGuard);
        if (alpha < 0.03) continue;

        ctx.save();
        ctx.translate(p.x, p.y);
        ctx.rotate(p.angle);
        ctx.globalAlpha = alpha;
        ctx.fillStyle = p.color;

        if (p.kind === 'capsule') {
          const len = p.len * (1 + p.energy * 0.55);
          const h = p.thick * (1 + p.energy * 0.18);
          const rad = h * 0.5;
          ctx.beginPath();
          ctx.roundRect(-len * 0.5, -h * 0.5, len, h, rad);
          ctx.fill();
        } else {
          const r = p.len * (1 + p.energy * 0.35);
          ctx.beginPath();
          ctx.arc(0, 0, r, 0, Math.PI * 2);
          ctx.fill();
        }
        ctx.restore();
      }

      pointer.vx *= 0.8;
      pointer.vy *= 0.8;
    }

    function loop() {
      if (!visible || reducedMotion.matches) { rafId = 0; return; }
      drawFrame(0.016);
      rafId = requestAnimationFrame(loop);
    }

    function start() {
      if (!rafId && visible && !reducedMotion.matches) rafId = requestAnimationFrame(loop);
    }

    host.addEventListener('pointermove', e => {
      if (!finePointer.matches || reducedMotion.matches) return;
      const rect = host.getBoundingClientRect();
      const nx = e.clientX - rect.left;
      const ny = e.clientY - rect.top;
      if (!pointer.active) {
        pointer.smoothX = nx;
        pointer.smoothY = ny;
      }
      pointer.vx = Math.max(-24, Math.min(24, nx - pointer.x));
      pointer.vy = Math.max(-24, Math.min(24, ny - pointer.y));
      pointer.x = nx;
      pointer.y = ny;
      pointer.active = true;
    }, { passive: true });

    host.addEventListener('pointerleave', () => { pointer.active = false; });

    host.addEventListener('pointerdown', e => {
      if (reducedMotion.matches || e.target?.closest?.('a, button, summary')) return;
      const rect = host.getBoundingClientRect();
      ripples.push({ x: e.clientX - rect.left, y: e.clientY - rect.top, radius: 12, strength: 1 });
    }, { passive: true });

    if ('IntersectionObserver' in window) {
      new IntersectionObserver(entries => {
        visible = entries[0]?.isIntersecting ?? true;
        if (visible) start();
      }, { threshold: 0.02 }).observe(host);
    }

    if ('ResizeObserver' in window) {
      new ResizeObserver(resize).observe(host);
    } else {
      window.addEventListener('resize', resize, { passive: true });
    }
    reducedMotion.addEventListener('change', () => {
      if (reducedMotion.matches) { cancelAnimationFrame(rafId); rafId = 0; drawFrame(0); }
      else start();
    });

    resize();
    start();
  }

  const heroCanvas = document.getElementById('agHeroCanvas');
  if (heroCanvas) {
    mountParticleField(heroCanvas, {
      desktopCount: 215,
      mobileCount: 68,
      centerX: 0.71,
      centerY: 0.48,
      spreadX: 0.35,
      spreadY: 0.43,
      protectLeft: true,
      dark: false,
      palette: ['#08786a', '#2563eb', '#0ea5a4', '#6366f1', '#64748b', '#08786a'],
    });
  }

  const finalCanvas = document.getElementById('agFinalCanvas');
  if (finalCanvas) {
    mountParticleField(finalCanvas, {
      desktopCount: 92,
      mobileCount: 40,
      centerX: 0.52,
      centerY: 0.5,
      spreadX: 0.46,
      spreadY: 0.44,
      protectLeft: false,
      dark: true,
      palette: ['#2dd4bf', '#60a5fa', '#818cf8', '#94a3b8'],
    });
  }

  /* ---------- 3b. 校园生活飘浮微粒 + 开源计划交互节点网络（滚出视口自动休眠） ---------- */
  const lifeCanvas = document.getElementById('agLifeCanvas');
  if (lifeCanvas) {
    mountParticleField(lifeCanvas, {
      desktopCount: 56,
      mobileCount: 24,
      centerX: 0.5,
      centerY: 0.5,
      spreadX: 0.52,
      spreadY: 0.48,
      protectLeft: false,
      dark: false,
      palette: ['#08786a', '#d97706', '#2563eb', '#64748b'],
    });
  }

  function mountConstellationField(canvas) {
    const ctx = canvas.getContext('2d');
    const host = canvas.parentElement;
    if (!ctx || !host) return;
    let width = 0, height = 0, dpr = 1, rafId = 0, visible = false;
    let nodes = [];
    const pointer = { x: -9999, y: -9999, active: false };

    function seed() {
      const count = window.innerWidth <= 720 ? 22 : 42;
      nodes = Array.from({ length: count }, (_, i) => ({
        x: Math.random() * width,
        y: Math.random() * height,
        vx: (Math.random() - 0.5) * 0.35,
        vy: (Math.random() - 0.5) * 0.35,
        r: 1.8 + (i % 3) * 0.7,
        color: i % 3 === 0 ? '#08786a' : i % 3 === 1 ? '#2563eb' : '#64748b',
      }));
    }

    function resize() {
      const rect = host.getBoundingClientRect();
      width = Math.max(1, Math.round(rect.width));
      height = Math.max(1, Math.round(rect.height));
      dpr = Math.min(window.devicePixelRatio || 1, 2);
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
      canvas.style.width = `${width}px`;
      canvas.style.height = `${height}px`;
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      seed();
      draw(false);
    }

    function draw(step) {
      ctx.clearRect(0, 0, width, height);
      const linkDist = window.innerWidth <= 720 ? 115 : 155;
      for (let i = 0; i < nodes.length; i++) {
        const n = nodes[i];
        if (step) {
          n.x += n.vx;
          n.y += n.vy;
          if (n.x < 0 || n.x > width) n.vx *= -1;
          if (n.y < 0 || n.y > height) n.vy *= -1;
          if (pointer.active) {
            const dx = pointer.x - n.x;
            const dy = pointer.y - n.y;
            const d = Math.hypot(dx, dy);
            if (d > 24 && d < 180) {
              n.x += (dx / d) * 0.25;
              n.y += (dy / d) * 0.25;
            }
          }
        }
        // 连接邻近节点形成克制的工程网络线条
        for (let j = i + 1; j < nodes.length; j++) {
          const m = nodes[j];
          const d = Math.hypot(n.x - m.x, n.y - m.y);
          if (d < linkDist) {
            const nearCursor = pointer.active && Math.hypot((n.x + m.x) * 0.5 - pointer.x, (n.y + m.y) * 0.5 - pointer.y) < 190;
            const alpha = (1 - d / linkDist) * (nearCursor ? 0.24 : 0.09);
            ctx.strokeStyle = nearCursor ? `rgba(8, 120, 106, ${alpha.toFixed(3)})` : `rgba(18, 19, 22, ${alpha.toFixed(3)})`;
            ctx.lineWidth = nearCursor ? 1.15 : 0.8;
            ctx.beginPath();
            ctx.moveTo(n.x, n.y);
            ctx.lineTo(m.x, m.y);
            ctx.stroke();
          }
        }
        ctx.fillStyle = n.color;
        ctx.globalAlpha = pointer.active && Math.hypot(n.x - pointer.x, n.y - pointer.y) < 180 ? 0.62 : 0.26;
        ctx.beginPath();
        ctx.arc(n.x, n.y, n.r, 0, Math.PI * 2);
        ctx.fill();
        ctx.globalAlpha = 1;
      }
    }

    function loop() {
      if (!visible || reducedMotion.matches) { rafId = 0; return; }
      draw(true);
      rafId = requestAnimationFrame(loop);
    }
    function start() {
      if (!rafId && visible && !reducedMotion.matches) rafId = requestAnimationFrame(loop);
    }

    host.addEventListener('pointermove', e => {
      if (!finePointer.matches || reducedMotion.matches) return;
      const rect = host.getBoundingClientRect();
      pointer.x = e.clientX - rect.left;
      pointer.y = e.clientY - rect.top;
      pointer.active = true;
    }, { passive: true });
    host.addEventListener('pointerleave', () => { pointer.active = false; });

    if ('IntersectionObserver' in window) {
      new IntersectionObserver(entries => {
        visible = entries[0]?.isIntersecting ?? false;
        if (visible) start();
      }, { threshold: 0.02 }).observe(host);
    }
    if ('ResizeObserver' in window) new ResizeObserver(resize).observe(host);
    else window.addEventListener('resize', resize, { passive: true });
    reducedMotion.addEventListener('change', () => {
      if (reducedMotion.matches) { cancelAnimationFrame(rafId); rafId = 0; draw(false); }
      else start();
    });
    resize();
  }

  const openCanvas = document.getElementById('agOpenCanvas');
  if (openCanvas) mountConstellationField(openCanvas);

  /* ---------- 3c. 产品轮播 / 校园生活章节背景色温同步 + 全章节光标环境光 ---------- */
  const productSection = document.getElementById('product');
  const storyPages = [...document.querySelectorAll('.story-page')];
  if (productSection && storyPages.length && 'MutationObserver' in window) {
    const syncStoryBg = () => {
      const idx = storyPages.findIndex(btn => btn.getAttribute('aria-pressed') === 'true');
      productSection.dataset.storyIdx = String(idx >= 0 ? idx : 0);
    };
    syncStoryBg();
    const mo = new MutationObserver(syncStoryBg);
    storyPages.forEach(btn => mo.observe(btn, { attributes: true, attributeFilter: ['aria-pressed'] }));
  }

  const lifeSection = document.getElementById('life');
  const lifeTabs = [...document.querySelectorAll('.life-tab')];
  if (lifeSection && lifeTabs.length && 'MutationObserver' in window) {
    const syncLifeBg = () => {
      const active = lifeTabs.find(t => t.getAttribute('aria-selected') === 'true' || t.classList.contains('active'));
      if (active?.dataset.tab) lifeSection.dataset.lifeView = active.dataset.tab;
    };
    syncLifeBg();
    const lmo = new MutationObserver(syncLifeBg);
    lifeTabs.forEach(tab => lmo.observe(tab, { attributes: true, attributeFilter: ['aria-selected', 'class'] }));
  }

  if (finePointer.matches && !reducedMotion.matches) {
    document.querySelectorAll('#product, #life, #open').forEach(section => {
      section.addEventListener('pointermove', e => {
        const rect = section.getBoundingClientRect();
        section.style.setProperty('--sx-px', `${(e.clientX - rect.left).toFixed(0)}px`);
        section.style.setProperty('--sy-px', `${(e.clientY - rect.top).toFixed(0)}px`);
      }, { passive: true });
    });
  }

  /* ---------- 4. 失重 3D 空间视差（Hero 舞台 + Product Tour 舞台） ---------- */
  if (finePointer.matches && !reducedMotion.matches) {
    const hero = document.querySelector('.hero');
    const heroVisual = document.querySelector('.hero-visual');
    if (hero && heroVisual) {
      let tx = 0, ty = 0, cx = 0, cy = 0, pRaf = 0;
      const tickHeroParallax = () => {
        cx += (tx - cx) * 0.1;
        cy += (ty - cy) * 0.1;
        heroVisual.style.setProperty('--px', cx.toFixed(4));
        heroVisual.style.setProperty('--py', cy.toFixed(4));
        if (Math.abs(tx - cx) > 0.001 || Math.abs(ty - cy) > 0.001) {
          pRaf = requestAnimationFrame(tickHeroParallax);
        } else {
          pRaf = 0;
        }
      };
      hero.addEventListener('pointermove', e => {
        const rect = hero.getBoundingClientRect();
        tx = ((e.clientX - rect.left) / rect.width - 0.5) * 2;
        ty = ((e.clientY - rect.top) / rect.height - 0.5) * 2;
        if (!pRaf) pRaf = requestAnimationFrame(tickHeroParallax);
      }, { passive: true });
      hero.addEventListener('pointerleave', () => {
        tx = 0; ty = 0;
        if (!pRaf) pRaf = requestAnimationFrame(tickHeroParallax);
      });
    }

    // 卡片光标微光追踪（--mx / --my）
    const spotlightTargets = document.querySelectorAll('.day-item, .story-stage, .life-panel, .repo-sheet, .contribute-links a, .community-banner, .start-note');
    spotlightTargets.forEach(card => {
      card.addEventListener('pointermove', e => {
        const rect = card.getBoundingClientRect();
        card.style.setProperty('--mx', `${(e.clientX - rect.left).toFixed(1)}px`);
        card.style.setProperty('--my', `${(e.clientY - rect.top).toFixed(1)}px`);
        // 舞台轻微 3D 倾斜（拖动切页时跳过，避免与 product-tour 拖拽冲突）
        if (card.classList.contains('story-stage') && !card.closest('.story-viewport.dragging')) {
          const rx = ((e.clientX - rect.left) / rect.width - 0.5) * 2;
          const ry = ((e.clientY - rect.top) / rect.height - 0.5) * 2;
          card.style.setProperty('--sx', rx.toFixed(3));
          card.style.setProperty('--sy', ry.toFixed(3));
        }
      }, { passive: true });
      card.addEventListener('pointerleave', () => {
        card.style.removeProperty('--sx');
        card.style.removeProperty('--sy');
      });
    });

    /* ---------- 5. 磁吸胶囊按钮（Magnetic Pills） ---------- */
    const magnets = document.querySelectorAll('.btn, .nav-download, .story-arrow');
    magnets.forEach(el => {
      el.addEventListener('pointermove', e => {
        if (el.disabled) return;
        const rect = el.getBoundingClientRect();
        const dx = (e.clientX - (rect.left + rect.width / 2)) / (rect.width / 2);
        const dy = (e.clientY - (rect.top + rect.height / 2)) / (rect.height / 2);
        el.style.setProperty('--mag-x', `${(dx * 4.5).toFixed(2)}px`);
        el.style.setProperty('--mag-y', `${(dy * 3.5).toFixed(2)}px`);
      }, { passive: true });
      el.addEventListener('pointerleave', () => {
        el.style.setProperty('--mag-x', '0px');
        el.style.setProperty('--mag-y', '0px');
      });
    });
  }

  /* ---------- 6. Day Strip 交互跳转（点击时间节点直达对应模块） ---------- */
  document.querySelectorAll('.day-item[data-target]').forEach(item => {
    const go = () => {
      const target = document.querySelector(item.dataset.target);
      if (!target) return;
      if (item.dataset.story !== undefined) {
        const storyBtn = document.querySelector(`.story-page[data-story="${item.dataset.story}"]`);
        storyBtn?.click();
      } else if (item.dataset.lifeTab) {
        const lifeBtn = document.getElementById(`life-tab-${item.dataset.lifeTab}`);
        lifeBtn?.click();
        target.scrollIntoView({ behavior: reducedMotion.matches ? 'instant' : 'smooth', block: 'start' });
      } else {
        target.scrollIntoView({ behavior: reducedMotion.matches ? 'instant' : 'smooth', block: 'start' });
      }
    };
    item.addEventListener('click', go);
    item.addEventListener('keydown', e => {
      if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); go(); }
    });
  });
})();
