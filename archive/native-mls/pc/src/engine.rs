//! 프로그램을 돌리는 두 스레드. 하나는 릴레이를 듣고, 하나는 화면을 만진다 — 긴 동작을 하는 중에도 「멈춰」를 듣기 위해서다.

use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use family_mls_ios_ffi::{HttpTransport, RoomError};

use crate::agent::{Agent, Status};
use crate::desktop::{start_clock, Brake, DeskResult, Desktop};
use crate::link::{Event, Link, Standing};
use crate::pairing::Pairing;
use crate::policy::AppRule;
use crate::session::Halt;
use crate::store::Store;

/// 릴레이가 새 소식을 기다려 주는 시간. 릴레이의 한도(25초)와 앞문의 제한보다 짧다.
const WAIT_MS: u32 = 20_000;
const UNREGISTERED_PAUSE: Duration = Duration::from_secs(5);
const OFFLINE_PAUSE_MAX: Duration = Duration::from_secs(30);
const TICK: Duration = Duration::from_millis(500);
/// 창을 닫은 뒤 오너에게 끝났다고 알릴 시간. 이보다 오래 걸리면 그냥 끈다 — 보이지 않는 프로그램이 남아 있지 않게.
const CLOSE_LIMIT: Duration = Duration::from_secs(40);

enum Job {
    Heard(Event),
    Begin(Vec<AppRule>, u32),
    Halt,
    Resume,
    End,
    Quit,
}

/// 화면에 보일 것.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Shown {
    pub status: Status,
    /// 방금 시킨 일을 하지 못한 까닭.
    pub trouble: Option<String>,
    /// 멈춤이나 끝내기를 눌렀고, 아직 그 결과가 나오지 않았다.
    pub stopping: bool,
}

pub struct Engine {
    jobs: Sender<Job>,
    brake: Arc<Brake>,
    /// 눌렀지만 아직 처리하지 못한 멈춤과 끝내기의 수.
    stops: Arc<AtomicU32>,
    shown: Arc<Mutex<Shown>>,
    quit: Arc<AtomicBool>,
    trust: Arc<AtomicBool>,
    worker: JoinHandle<()>,
}

impl Engine {
    /// `desktop` 은 화면을 만질 스레드에서 한 번 부른다(윈도우의 화면 도구는 만든 스레드에서만 쓴다). `changed` 는 [`Shown`] 이 달라질 때마다
    /// 그 스레드에서 부른다.
    pub fn start<D: Desktop>(
        pairing: Pairing, transport: Arc<dyn HttpTransport>, store: Arc<dyn Store>,
        desktop: impl FnOnce(Arc<Brake>) -> DeskResult<D> + Send + 'static, changed: impl Fn(&Shown) + Send + 'static,
    ) -> Result<Engine, RoomError> {
        let brake = Arc::new(Brake::default());
        let clock = start_clock();
        let mut link = Link::open(pairing.clone(), transport, store.clone(), brake.clone(), clock.clone())?;
        let mut agent = Agent::new(pairing, link.rooms(), store, brake.clone(), clock)?;
        let (jobs, inbox) = channel();
        let (quit, trust) = (Arc::new(AtomicBool::new(false)), Arc::new(AtomicBool::new(false)));
        let (shown, stops) = (Arc::new(Mutex::new(Shown::default())), Arc::new(AtomicU32::new(0)));

        let (to_worker, stop, confirmed) = (jobs.clone(), quit.clone(), trust.clone());
        std::thread::spawn(move || listen(&mut link, &to_worker, &stop, &confirmed));
        let (screen, brake_there, left) = (shown.clone(), brake.clone(), stops.clone());
        let worker = std::thread::spawn(move || {
            let show = |mut next: Shown| {
                next.stopping = left.load(Ordering::SeqCst) > 0;
                let mut now = screen.lock().unwrap_or_else(|p| p.into_inner());
                if *now != next {
                    *now = next.clone();
                    drop(now);
                    changed(&next);
                }
            };
            match desktop(brake_there) {
                Ok(desk) => work(&mut agent, &desk, &inbox, &left, show),
                Err(err) => show(Shown { trouble: Some(format!("화면을 쓸 수 없습니다: {err}")), ..Shown::default() }),
            }
        });
        Ok(Engine { jobs, brake, stops, shown, quit, trust, worker })
    }

    pub fn shown(&self) -> Shown {
        self.shown.lock().unwrap_or_else(|p| p.into_inner()).clone()
    }

    /// 하던 동작을 그 자리에서 끊는다. 대화방에 알리는 데 오래 걸려도 눌린 것은 바로 보이게 적어 둔다.
    fn stop(&self, job: Job) {
        self.brake.press();
        self.stops.fetch_add(1, Ordering::SeqCst);
        self.shown.lock().unwrap_or_else(|p| p.into_inner()).stopping = true;
        let _ = self.jobs.send(job);
    }

    pub fn begin(&self, rules: Vec<AppRule>, minutes: u32) {
        let _ = self.jobs.send(Job::Begin(rules, minutes));
    }

    /// 하던 동작을 그 자리에서 끊고 멈춘다.
    pub fn halt(&self) {
        self.stop(Job::Halt);
    }

    pub fn resume(&self) {
        let _ = self.jobs.send(Job::Resume);
    }

    /// 지금 대화방에 있는 오너 기기들을 믿는다. 기다리던 것이 돌아온 뒤에 반영된다([`WAIT_MS`] 안).
    pub fn trust_owners(&self) {
        self.trust.store(true, Ordering::SeqCst);
    }

    /// 하던 동작을 그 자리에서 끊고 조작을 끝낸다.
    pub fn end(&self) {
        self.stop(Job::End);
    }

    /// 조작을 끝내고, 그것을 오너에게 알릴 때까지 기다린다([`CLOSE_LIMIT`] 까지만). 릴레이를 듣던 스레드는 기다리던 것이 돌아오면 스스로 멎는다.
    pub fn close(self) {
        self.end();
        self.quit.store(true, Ordering::SeqCst);
        let _ = self.jobs.send(Job::Quit);
        let start = Instant::now();
        while !self.worker.is_finished() && start.elapsed() < CLOSE_LIMIT {
            std::thread::sleep(Duration::from_millis(20));
        }
    }
}

fn listen(link: &mut Link, jobs: &Sender<Job>, quit: &AtomicBool, trust: &AtomicBool) {
    let mut pause = Duration::ZERO;
    let mut standing = None;
    while !quit.load(Ordering::SeqCst) {
        let confirmed = trust.swap(false, Ordering::SeqCst);
        if confirmed {
            // 적어 두지 못했으면 이번에만 믿고, 다시 켤 때 또 묻는다.
            let _ = link.trust_owners();
        }
        for event in link.turn(if confirmed { 0 } else { WAIT_MS }) {
            if let Event::Standing(now) = &event {
                standing = Some(now.clone());
            }
            if jobs.send(Job::Heard(event)).is_err() {
                return;
            }
        }
        pause = match standing {
            Some(Standing::Offline(_)) => (pause * 2).clamp(Duration::from_secs(1), OFFLINE_PAUSE_MAX),
            Some(Standing::Unregistered(_)) => UNREGISTERED_PAUSE,
            _ => Duration::ZERO,
        };
        let mut left = pause;
        while !left.is_zero() && !quit.load(Ordering::SeqCst) {
            let nap = left.min(TICK);
            std::thread::sleep(nap);
            left -= nap;
        }
    }
}

fn work(agent: &mut Agent, desk: &dyn Desktop, inbox: &Receiver<Job>, stops: &AtomicU32, show: impl Fn(Shown)) {
    let mut trouble = None;
    loop {
        let job = match inbox.recv_timeout(TICK) {
            Err(RecvTimeoutError::Disconnected) => return,
            job => job.ok(),
        };
        let stop = matches!(job, Some(Job::Halt | Job::End));
        match job {
            Some(Job::Heard(event)) => {
                if matches!(event, Event::Standing(_)) {
                    trouble = None;
                }
                agent.on(event, desk);
            }
            Some(Job::Begin(rules, minutes)) => trouble = agent.begin(rules, minutes).err(),
            Some(Job::Halt) => agent.halt(Halt::Here),
            Some(Job::Resume) => agent.resume(Halt::Here),
            Some(Job::End) => {
                trouble = None;
                agent.end("PC 앞에서 끝냈습니다");
            }
            Some(Job::Quit) => return,
            None => {}
        }
        if stop {
            stops.fetch_sub(1, Ordering::SeqCst);
        }
        agent.tick();
        show(Shown { status: agent.status(), trouble: trouble.clone(), stopping: false });
    }
}
