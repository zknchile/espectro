use crate::{
    audio::Capture,
    bars::{self, Bars},
    brain::{self, Brain},
    forest::Forest,
    metal_scene::{MetalScene, Scene},
    rhythm::{Rhythm, RhythmDetector},
    spectrum::{BAR_COUNT, Spectrum},
};
use gpui::{
    App, Bounds, Context, CursorStyle, Div, FocusHandle, IntoElement, KeyBinding, Menu, MenuItem,
    MouseButton, Pixels, Point, Role, Stateful, TitlebarOptions, Toggled, Window, WindowBounds,
    WindowOptions, actions, canvas, div, prelude::*, px, rgb, size,
};
use std::{
    cell::{Cell, RefCell},
    process::ExitCode,
    rc::Rc,
    sync::{Arc, Mutex, mpsc},
    thread,
    time::{Duration, Instant},
};

actions!(
    espectro,
    [
        Quit,
        ShowBars,
        ShowTunnel,
        ShowTribute,
        ShowLake,
        ShowBrain,
        ShowForest,
        ShowCalmLake,
        ShowRainForest,
        ShowOvercastCoast,
        ShowAudi
    ]
);

const FRAME_PERIOD: Duration = Duration::from_nanos(16_666_667);
const IDLE_PERIOD: Duration = Duration::from_millis(250);
const GREEN: u32 = 0x83ff9f;
const UPDATE_PERIOD: Duration = Duration::from_millis(16);
const SIGNAL_THRESHOLD: f32 = 0.0001;
const AUDIO_BUFFER_GRACE: Duration = Duration::from_millis(65);

// Keep display-link jitter from causing drift. A deadline further away
// than the new period means audio resumed, so draw on this tick.
fn advance_deadline(next: &mut Instant, now: Instant, idle: bool) -> bool {
    let period = if idle { IDLE_PERIOD } else { FRAME_PERIOD };
    let wait = next.saturating_duration_since(now);
    if wait > Duration::from_millis(1) && wait <= period {
        return false;
    }
    if wait > period || now.saturating_duration_since(*next) >= FRAME_PERIOD / 4 {
        *next = now;
    }
    *next += period;
    true
}

#[derive(Clone, PartialEq)]
enum Status {
    Connecting,
    Waiting(f64),
    Playing(f64),
    Failed(Arc<str>),
}

impl Status {
    fn text(&self) -> String {
        match self {
            Self::Connecting => "Conectando con Música…".into(),
            Self::Waiting(rate) => format!(
                "Sin señal · {:.1} kHz · Reproduce en Música y revisa el permiso de audio.",
                rate / 1000.0
            ),
            Self::Playing(rate) => format!("Recibiendo audio · {:.1} kHz", rate / 1000.0),
            Self::Failed(error) => error.to_string(),
        }
    }
}

#[derive(Clone)]
struct Frame {
    status: Status,
    levels: [f32; BAR_COUNT],
    peaks: [f32; BAR_COUNT],
    rhythm: Rhythm,
    audio_active: bool,
    last_bass_attack: Option<Instant>,
}

impl Frame {
    fn connecting() -> Self {
        Self {
            status: Status::Connecting,
            levels: [0.0; BAR_COUNT],
            peaks: [0.0; BAR_COUNT],
            rhythm: Rhythm::default(),
            audio_active: false,
            last_bass_attack: None,
        }
    }
}

fn connect() -> Result<(Capture, Spectrum, RhythmDetector), String> {
    let capture = Capture::start()?;
    let spectrum = Spectrum::new(capture.sample_rate())
        .ok_or_else(|| "No se pudo iniciar el análisis de frecuencias.".to_string())?;
    let detector = RhythmDetector::new(capture.sample_rate());
    Ok((capture, spectrum, detector))
}

fn analyze(commands: mpsc::Receiver<bool>, published: Arc<Mutex<Frame>>, enabled: bool) {
    let mut input = enabled.then(connect);
    let mut frame = Frame::connecting();
    let mut samples = [0.0_f32; 8192];
    let mut last_signal = None;
    let mut last_update = Instant::now();

    loop {
        let now = Instant::now();
        let elapsed = now.duration_since(last_update).as_secs_f32();
        last_update = now;
        match &mut input {
            Some(Ok((capture, spectrum, detector))) => {
                let count = capture.read(&mut samples);
                let chunk = &samples[..count];
                let target = if chunk.is_empty() {
                    [0.0; BAR_COUNT]
                } else {
                    if chunk.iter().any(|sample| sample.abs() > SIGNAL_THRESHOLD) {
                        last_signal = Some(now);
                    }
                    spectrum.push(chunk);
                    spectrum.levels()
                };
                let treble = target[22..].iter().sum::<f32>() / (BAR_COUNT - 22) as f32;
                frame.rhythm = detector.update(chunk, treble, elapsed);
                if frame.rhythm.attacked {
                    frame.last_bass_attack = Some(now);
                }
                // Capture buffers can arrive less often than the visual refreshes.
                frame.audio_active = last_signal
                    .is_some_and(|signal| now.duration_since(signal) < AUDIO_BUFFER_GRACE);
                frame.status = if last_signal
                    .is_some_and(|signal| now.duration_since(signal) < Duration::from_millis(350))
                {
                    Status::Playing(capture.sample_rate())
                } else {
                    Status::Waiting(capture.sample_rate())
                };
                for ((level, peak), target) in
                    frame.levels.iter_mut().zip(&mut frame.peaks).zip(target)
                {
                    let time_constant = if target > *level { 0.027 } else { 0.20 };
                    *level += (target - *level) * (1.0 - (-elapsed / time_constant).exp());
                    *peak = (*peak - 0.65 * elapsed).max(*level);
                }
            }
            Some(Err(error)) => frame.status = Status::Failed(Arc::from(error.as_str())),
            None => (),
        }
        *published.lock().unwrap() = frame.clone();

        let command = if matches!(input, Some(Ok(_))) {
            match commands.recv_timeout(UPDATE_PERIOD) {
                Ok(enabled) => Ok(enabled),
                Err(mpsc::RecvTimeoutError::Timeout) => continue,
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
            }
        } else {
            commands.recv()
        };
        let Ok(mut enabled) = command else { break };
        while let Ok(next) = commands.try_recv() {
            enabled = next;
        }
        drop(input);
        frame = Frame::connecting();
        *published.lock().unwrap() = frame.clone();
        last_signal = None;
        input = enabled.then(connect);
        last_update = Instant::now();
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mode {
    Bars,
    Tunnel,
    AppleTribute,
    Lake,
    Brain,
    Forest,
    CalmLake,
    RainForest,
    OvercastCoast,
    Audi,
}

impl Mode {
    fn uses_music(self) -> bool {
        !matches!(
            self,
            Self::CalmLake | Self::RainForest | Self::OvercastCoast
        )
    }
}

struct Visualizer {
    frame: Arc<Mutex<Frame>>,
    audio_commands: mpsc::Sender<bool>,
    focus: FocusHandle,
    mode: Mode,
    bars: Rc<RefCell<Bars>>,
    tunnel: Option<Rc<RefCell<MetalScene>>>,
    tribute: Option<Rc<RefCell<MetalScene>>>,
    lake: Option<Rc<RefCell<MetalScene>>>,
    calm_lake: Option<Rc<RefCell<MetalScene>>>,
    rain_forest: Option<Rc<RefCell<MetalScene>>>,
    overcast_coast: Option<Rc<RefCell<MetalScene>>>,
    audi: Option<Rc<RefCell<MetalScene>>>,
    brain: Option<Rc<RefCell<Brain>>>,
    brain_drag: Option<Point<Pixels>>,
    forest: Rc<RefCell<Forest>>,
    forest_frame: Instant,
    toolbar: Option<gpui::Entity<Toolbar>>,
    next_draw: Instant,
    scheduled: bool,
    quiet_since: Option<Instant>,
}

impl Visualizer {
    fn start(window: &mut Window, cx: &mut Context<Self>, calm: bool) -> Self {
        let frame = Arc::new(Mutex::new(Frame::connecting()));
        let (audio_commands, commands) = mpsc::channel();
        let published = Arc::clone(&frame);
        thread::spawn(move || analyze(commands, published, !calm));
        let focus = cx.focus_handle();
        window.focus(&focus, cx);
        Self {
            frame,
            audio_commands,
            focus,
            mode: if calm { Mode::CalmLake } else { Mode::Bars },
            bars: Rc::new(RefCell::new(Bars::default())),
            tunnel: None,
            tribute: None,
            lake: None,
            calm_lake: if calm {
                Self::make_scene(Scene::CalmLake)
            } else {
                None
            },
            rain_forest: None,
            overcast_coast: None,
            audi: None,
            brain: None,
            brain_drag: None,
            forest: Rc::new(RefCell::new(Forest::default())),
            forest_frame: Instant::now(),
            toolbar: None,
            next_draw: Instant::now(),
            scheduled: false,
            quiet_since: None,
        }
    }

    fn make_scene(scene: Scene) -> Option<Rc<RefCell<MetalScene>>> {
        MetalScene::new(scene).map(|renderer| Rc::new(RefCell::new(renderer)))
    }

    fn select(&mut self, mode: Mode, cx: &mut Context<Self>) {
        let uses_music = mode.uses_music();
        if uses_music != self.mode.uses_music() {
            if uses_music {
                *self.frame.lock().unwrap() = Frame::connecting();
            }
            let _ = self.audio_commands.send(uses_music);
        }
        let scene = match mode {
            Mode::Bars | Mode::Brain | Mode::Forest => None,
            Mode::Tunnel => Some((&mut self.tunnel, Scene::Tunnel)),
            Mode::AppleTribute => Some((&mut self.tribute, Scene::AppleTribute)),
            Mode::Lake => Some((&mut self.lake, Scene::Lake)),
            Mode::CalmLake => Some((&mut self.calm_lake, Scene::CalmLake)),
            Mode::RainForest => Some((&mut self.rain_forest, Scene::RainForest)),
            Mode::OvercastCoast => Some((&mut self.overcast_coast, Scene::OvercastCoast)),
            Mode::Audi => Some((&mut self.audi, Scene::Audi)),
        };
        if let Some((renderer, scene)) = scene
            && renderer
                .as_ref()
                .is_none_or(|renderer| renderer.borrow().failed())
        {
            *renderer = Self::make_scene(scene);
        }
        if mode == Mode::Forest && self.mode != Mode::Forest {
            self.forest_frame = Instant::now();
            self.forest.borrow_mut().advance(
                0.0,
                Rhythm::default(),
                false,
                self.frame.lock().unwrap().last_bass_attack,
            );
        }
        self.brain_drag = None;
        self.mode = mode;
        self.quiet_since = None;
        cx.notify();
    }

    // A display-link tick need not rebuild the view. Keep a single callback
    // pending, even when mouse events or resizes cause additional draws.
    fn schedule(&mut self, window: &Window, cx: &Context<Self>) {
        if self.scheduled {
            return;
        }
        self.scheduled = true;
        let owner = cx.weak_entity();
        window.on_next_frame(move |window, cx| {
            let _ = owner.update(cx, |this, cx| {
                this.scheduled = false;
                let now = Instant::now();
                let idle = this
                    .quiet_since
                    .is_some_and(|t| now.duration_since(t) > Duration::from_secs(3))
                    && !this.frame.lock().unwrap().audio_active;
                if advance_deadline(&mut this.next_draw, now, idle) {
                    cx.notify();
                } else {
                    this.schedule(window, cx);
                }
            });
        });
    }
}

// Let GPUI retain the toolbar's display list between animation frames.
// Measure the flex layout again whenever text, wrapping or selection changes.
struct Toolbar {
    owner: gpui::WeakEntity<Visualizer>,
    mode: Mode,
    status: Status,
    viewport: gpui::Size<Pixels>,
    height: Rc<Cell<Option<Pixels>>>,
    audio_commands: mpsc::Sender<bool>,
}

impl Toolbar {
    fn mode_button(
        &self,
        id: &'static str,
        label: &'static str,
        shortcut: &'static str,
        mode: Mode,
        cx: &mut Context<Self>,
    ) -> Stateful<Div> {
        let selected = self.mode == mode;
        div()
            .id(id)
            .role(Role::Button)
            .aria_label(label)
            .aria_keyshortcuts(shortcut)
            .aria_toggled(if selected {
                Toggled::True
            } else {
                Toggled::False
            })
            .cursor_pointer()
            .flex_shrink_0()
            .rounded_md()
            .px_3()
            .py_1()
            .text_sm()
            .bg(rgb(if selected { 0x314a40 } else { 0x151f1c }))
            .text_color(rgb(if selected { 0xcbffdc } else { 0xbac8c0 }))
            .hover(|style| style.bg(rgb(0x263a33)))
            .child(label)
            .on_click(cx.listener(move |this, _, _, cx| {
                let _ = this.owner.update(cx, |owner, cx| owner.select(mode, cx));
            }))
    }
}

impl Render for Toolbar {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let status = self.status.text();
        let signal_color = if matches!(self.status, Status::Playing(_)) {
            GREEN
        } else {
            0xb9c5be
        };

        let height = self.height.clone();
        div()
            .w_full()
            .on_children_prepainted(move |children, _, _| {
                if let Some(child) = children.first() {
                    height.set(Some(child.size.height));
                }
            })
            .child(
                div()
                    .flex()
                    .items_center()
                    .justify_between()
                    .gap_3()
                    .child(
                        div()
                            .flex()
                            .flex_wrap()
                            .gap_1()
                            .rounded_lg()
                            .bg(rgb(0x151f1c))
                            .p_1()
                            .child(self.mode_button(
                                "mode-bars",
                                "Barras",
                                "Meta+1",
                                Mode::Bars,
                                cx,
                            ))
                            .child(self.mode_button(
                                "mode-tunnel",
                                "Túnel",
                                "Meta+2",
                                Mode::Tunnel,
                                cx,
                            ))
                            .child(self.mode_button(
                                "mode-tribute",
                                "Tributo",
                                "Meta+3",
                                Mode::AppleTribute,
                                cx,
                            ))
                            .child(self.mode_button(
                                "mode-lake",
                                "Lago 3D",
                                "Meta+4",
                                Mode::Lake,
                                cx,
                            ))
                            .child(self.mode_button(
                                "mode-brain",
                                "Cerebro 3D",
                                "Meta+5",
                                Mode::Brain,
                                cx,
                            ))
                            .child(self.mode_button(
                                "mode-forest",
                                "Bosque 32 bits",
                                "Meta+6",
                                Mode::Forest,
                                cx,
                            ))
                            .child(self.mode_button(
                                "mode-calm-lake",
                                "Lago en calma",
                                "Meta+7",
                                Mode::CalmLake,
                                cx,
                            ))
                            .child(self.mode_button(
                                "mode-rain-forest",
                                "Bosque después de la lluvia",
                                "Meta+8",
                                Mode::RainForest,
                                cx,
                            ))
                            .child(self.mode_button(
                                "mode-overcast-coast",
                                "Costa en un día nublado",
                                "Meta+9",
                                Mode::OvercastCoast,
                                cx,
                            ))
                            .child(self.mode_button(
                                "mode-audi",
                                "Audi Q3",
                                "Meta+0",
                                Mode::Audi,
                                cx,
                            )),
                    )
                    .when(self.mode.uses_music(), |toolbar| {
                        toolbar
                            .child(
                                div()
                                    .min_w(px(85.0))
                                    .flex_1()
                                    .text_sm()
                                    .text_color(rgb(signal_color))
                                    .child(status),
                            )
                            .child(
                                div()
                                    .id("reconnect")
                                    .role(Role::Button)
                                    .aria_label("Reconectar")
                                    .flex_shrink_0()
                                    .cursor_pointer()
                                    .rounded_md()
                                    .px_3()
                                    .py_1()
                                    .border_1()
                                    .border_color(rgb(0x35483c))
                                    .hover(|style| style.bg(rgb(0x25382b)))
                                    .text_sm()
                                    .child("Reconectar")
                                    .on_click(cx.listener(|this, _, _, _| {
                                        let _ = this.audio_commands.send(true);
                                    })),
                            )
                    }),
            )
    }
}

impl Render for Visualizer {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let frame = if self.mode.uses_music() {
            self.frame.lock().unwrap().clone()
        } else {
            Frame::connecting()
        };
        if matches!(self.mode, Mode::Audi | Mode::Lake | Mode::Bars) && !frame.audio_active {
            self.quiet_since.get_or_insert_with(Instant::now);
        } else {
            self.quiet_since = None;
        }
        self.schedule(window, cx);
        let viewport = window.viewport_size();
        if self.toolbar.as_ref().is_none_or(|entity| {
            let toolbar = entity.read(cx);
            toolbar.mode != self.mode
                || toolbar.status != frame.status
                || toolbar.viewport != viewport
        }) {
            let owner = cx.weak_entity();
            self.toolbar = Some(cx.new(|_| Toolbar {
                owner,
                mode: self.mode,
                status: frame.status,
                viewport,
                height: Rc::new(Cell::new(None)),
                audio_commands: self.audio_commands.clone(),
            }));
        }
        let toolbar = self.toolbar.as_ref().unwrap().clone();
        let height = toolbar.read(cx).height.get();
        let toolbar = match height {
            Some(height) => toolbar.cached(gpui::StyleRefinement::default().h(height).w_full()),
            None => toolbar.into_element(),
        };

        let content = div().relative().flex_1().overflow_hidden().rounded_md();
        let content = match self.mode {
            Mode::Bars => {
                let renderer = self.bars.clone();
                content.bg(rgb(bars::BACKGROUND)).p_3().child(
                    canvas(
                        |_, _, _| (),
                        move |bounds, (), window, _| {
                            renderer.borrow_mut().paint(
                                bounds,
                                window,
                                &frame.levels,
                                &frame.peaks,
                            );
                        },
                    )
                    .size_full(),
                )
            }
            Mode::Brain => {
                let renderer = self
                    .brain
                    .get_or_insert_with(|| Rc::new(RefCell::new(Brain::with_metal())))
                    .clone();
                renderer.borrow_mut().advance(
                    &frame.levels,
                    frame.rhythm,
                    frame.audio_active,
                    self.brain_drag.is_some(),
                );
                content
                    .bg(rgb(brain::BACKGROUND))
                    .cursor(CursorStyle::OpenHand)
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(|this, event: &gpui::MouseDownEvent, _, _| {
                            this.brain_drag = Some(event.position);
                        }),
                    )
                    .on_mouse_move(cx.listener(|this, event: &gpui::MouseMoveEvent, _, _| {
                        if event.pressed_button == Some(MouseButton::Left)
                            && let Some(previous) = this.brain_drag.replace(event.position)
                            && let Some(brain) = &this.brain
                        {
                            brain.borrow_mut().rotate(event.position - previous);
                        }
                    }))
                    .on_mouse_up(
                        MouseButton::Left,
                        cx.listener(|this, _, _, _| {
                            this.brain_drag = None;
                        }),
                    )
                    .on_mouse_up_out(
                        MouseButton::Left,
                        cx.listener(|this, _, _, _| {
                            this.brain_drag = None;
                        }),
                    )
                    .child(
                        canvas(
                            |_, _, _| (),
                            move |bounds, (), window, _| {
                                renderer.borrow_mut().paint(bounds, window)
                            },
                        )
                        .size_full(),
                    )
            }
            Mode::Forest => {
                let now = Instant::now();
                let elapsed = (now - self.forest_frame).as_secs_f32().min(0.05);
                self.forest_frame = now;
                let forest = self.forest.clone();
                forest.borrow_mut().advance(
                    elapsed,
                    frame.rhythm,
                    frame.audio_active,
                    frame.last_bass_attack,
                );
                content.child(
                    canvas(
                        |_, _, _| (),
                        move |bounds, (), window, _| forest.borrow_mut().paint(bounds, window),
                    )
                    .size_full(),
                )
            }
            mode => {
                let (renderer, background) = match mode {
                    Mode::Tunnel => (&self.tunnel, 0x080916),
                    Mode::AppleTribute => (&self.tribute, 0x000000),
                    Mode::Lake => (&self.lake, 0x080b17),
                    Mode::CalmLake => (&self.calm_lake, 0x52746c),
                    Mode::RainForest => (&self.rain_forest, 0x49604c),
                    Mode::OvercastCoast => (&self.overcast_coast, 0x889da4),
                    Mode::Audi => (&self.audi, 0x172331),
                    Mode::Bars | Mode::Brain | Mode::Forest => unreachable!(),
                };
                let content = content.bg(rgb(background));
                match renderer.clone() {
                    Some(renderer) if !renderer.borrow().failed() => {
                        let parameters = if mode.uses_music() {
                            renderer
                                .borrow_mut()
                                .advance(frame.rhythm, frame.audio_active)
                        } else {
                            renderer.borrow_mut().advance_silent()
                        };
                        content.child(
                            canvas(
                                |_, _, _| (),
                                move |bounds, (), window, _| {
                                    renderer.borrow().paint(bounds, parameters, window)
                                },
                            )
                            .size_full(),
                        )
                    }
                    _ => content
                        .flex()
                        .items_center()
                        .justify_center()
                        .text_sm()
                        .child("Metal no pudo iniciar esta visualización."),
                }
            }
        };

        div()
            .id("visualizer")
            .role(Role::Application)
            .aria_label("Espectro")
            .track_focus(&self.focus)
            .on_action(cx.listener(|this, _: &ShowBars, _, cx| this.select(Mode::Bars, cx)))
            .on_action(cx.listener(|this, _: &ShowTunnel, _, cx| this.select(Mode::Tunnel, cx)))
            .on_action(
                cx.listener(|this, _: &ShowTribute, _, cx| this.select(Mode::AppleTribute, cx)),
            )
            .on_action(cx.listener(|this, _: &ShowLake, _, cx| this.select(Mode::Lake, cx)))
            .on_action(cx.listener(|this, _: &ShowBrain, _, cx| this.select(Mode::Brain, cx)))
            .on_action(cx.listener(|this, _: &ShowForest, _, cx| this.select(Mode::Forest, cx)))
            .on_action(cx.listener(|this, _: &ShowCalmLake, _, cx| this.select(Mode::CalmLake, cx)))
            .on_action(
                cx.listener(|this, _: &ShowRainForest, _, cx| this.select(Mode::RainForest, cx)),
            )
            .on_action(cx.listener(|this, _: &ShowAudi, _, cx| this.select(Mode::Audi, cx)))
            .on_action(cx.listener(|this, _: &ShowOvercastCoast, _, cx| {
                this.select(Mode::OvercastCoast, cx)
            }))
            .size_full()
            .flex()
            .flex_col()
            .bg(rgb(if self.mode == Mode::AppleTribute {
                0x000000
            } else {
                0x0d1511
            }))
            .text_color(rgb(0xecf4ef))
            .p_5()
            .gap_3()
            .child(toolbar)
            .child(content)
            .when(self.mode == Mode::Bars, |root| {
                root.child(
                    div()
                        .flex()
                        .justify_between()
                        .text_xs()
                        .text_color(rgb(0xb9c5be))
                        .child("40 Hz · Graves")
                        .child("16 kHz · Agudos"),
                )
            })
            .when(self.mode == Mode::Brain, |root| {
                root.child(
                    div()
                        .flex()
                        .items_center()
                        .justify_between()
                        .gap_3()
                        .text_xs()
                        .text_color(rgb(0xb9c5be))
                        .child(
                            div().flex().gap_3().children(
                                ["Graves", "Medios", "Agudos"]
                                    .into_iter()
                                    .zip(brain::BAND_COLORS)
                                    .map(|(label, color)| {
                                        div().text_color(rgb(color)).child(label)
                                    }),
                            ),
                        )
                        .child("Arrastra para girar"),
                )
            })
    }
}

pub fn run(calm: bool) -> ExitCode {
    let exit_code = Rc::new(std::cell::Cell::new(ExitCode::SUCCESS));
    let app_exit_code = exit_code.clone();
    gpui_platform::application().run(move |cx: &mut App| {
        let bounds = Bounds::centered(None, size(px(1275.0), px(637.5)), cx);
        cx.on_action(|_: &Quit, cx: &mut App| cx.quit());
        cx.bind_keys([
            KeyBinding::new("cmd-q", Quit, None),
            KeyBinding::new("cmd-1", ShowBars, None),
            KeyBinding::new("cmd-2", ShowTunnel, None),
            KeyBinding::new("cmd-3", ShowTribute, None),
            KeyBinding::new("cmd-4", ShowLake, None),
            KeyBinding::new("cmd-5", ShowBrain, None),
            KeyBinding::new("cmd-6", ShowForest, None),
            KeyBinding::new("cmd-7", ShowCalmLake, None),
            KeyBinding::new("cmd-8", ShowRainForest, None),
            KeyBinding::new("cmd-9", ShowOvercastCoast, None),
            KeyBinding::new("cmd-0", ShowAudi, None),
        ]);
        cx.set_menus([
            Menu::new("Espectro").items([MenuItem::action("Salir de Espectro", Quit)]),
            Menu::new("Visualización").items([
                MenuItem::action("Barras", ShowBars),
                MenuItem::action("Túnel", ShowTunnel),
                MenuItem::action("Tributo", ShowTribute),
                MenuItem::action("Lago 3D", ShowLake),
                MenuItem::action("Cerebro 3D", ShowBrain),
                MenuItem::action("Bosque 32 bits", ShowForest),
                MenuItem::action("Lago en calma", ShowCalmLake),
                MenuItem::action("Bosque después de la lluvia", ShowRainForest),
                MenuItem::action("Costa en un día nublado", ShowOvercastCoast),
                MenuItem::action("Audi Q3 Sportback", ShowAudi),
            ]),
        ]);
        cx.on_window_closed(|cx, _| {
            if cx.windows().is_empty() {
                cx.quit();
            }
        })
        .detach();
        match cx.open_window(
            WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                low_power_frame_interval: Some(FRAME_PERIOD),
                window_min_size: Some(size(px(520.0), px(260.0))),
                titlebar: Some(TitlebarOptions {
                    title: Some("Espectro".into()),
                    ..Default::default()
                }),
                ..Default::default()
            },
            move |window, cx| cx.new(|cx| Visualizer::start(window, cx, calm)),
        ) {
            Ok(_) => cx.activate(true),
            Err(error) => {
                eprintln!("No se pudo abrir Espectro: {error}");
                app_exit_code.set(ExitCode::FAILURE);
                cx.quit();
            }
        }
    });
    exit_code.get()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn display_ticks_keep_sixty_frames_and_resume_from_idle() {
        let start = Instant::now();
        for hz in [60, 120] {
            let mut next = start;
            let frames = (0..hz)
                .filter(|i| {
                    let tick = start + Duration::from_secs_f64(*i as f64 / hz as f64);
                    advance_deadline(&mut next, tick, false)
                })
                .count();
            assert_eq!(frames, 60);
        }
        let mut next = start;
        assert!(advance_deadline(&mut next, start, true));
        let resume = start + FRAME_PERIOD;
        assert!(!advance_deadline(&mut next, resume, true));
        assert!(advance_deadline(&mut next, resume, false));
        assert_eq!(next, resume + FRAME_PERIOD);
    }
}
