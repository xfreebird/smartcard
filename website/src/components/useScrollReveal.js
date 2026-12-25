import {useEffect, useRef} from 'react';

const frames = [{opacity: .25, transform: 'translateY(18px)'}, {opacity: 1, transform: 'translateY(0)'}];

// Progressive enhancement: the server renders everything in its final place. In a browser, content still
// below the screen waits in the first frame of a short entrance and plays it once when it comes into view.
// Waiting there matters: content that showed finished and then dropped back to start was a visible jump,
// most of all on a phone, where the page moves under the finger before the observer answers.
export default function useScrollReveal() {
 const root = useRef(null);
 useEffect(() => {
  const container = root.current;
  const motion = window.matchMedia('(prefers-reduced-motion: reduce)');
  if (!container || !window.IntersectionObserver || !Element.prototype.animate) return;
  const animations = new Map();
  const seen = new WeakSet();
  const targets = container.querySelectorAll(
   '.scenes-intro > *, .scene-copy > *, .scene-visual, .features > h2, .feature-intro, .feature-grid article, .trust-section > *, .final-cta > *'
  );
  const observer = new IntersectionObserver(entries => {
   for (const {target, isIntersecting} of entries) {
    if (!isIntersecting) continue;
    observer.unobserve(target);
    const animation = animations.get(target);
    if (!animation || seen.has(target)) continue;
    seen.add(target);
    if (target.contains(document.activeElement)) {
     animation.cancel();
     animations.delete(target);
     continue;
    }
    animation.onfinish = () => animations.delete(target);
    animation.play();
   }
  }, {threshold: .08});
  const cancelAnimations = () => {
   for (const animation of animations.values()) animation.cancel();
   animations.clear();
  };
  const configure = () => {
   observer.disconnect();
   cancelAnimations();
   if (motion.matches) return;
   for (const target of targets) {
    if (seen.has(target)) continue;
    // What is already on the screen, or above it, stays as it is: it has been read.
    if (target.getBoundingClientRect().top < window.innerHeight) {
     seen.add(target);
     continue;
    }
    const index = target.matches('.feature-grid article')
     ? [...target.parentElement.children].indexOf(target) : 0;
    const animation = target.animate(frames,
     {duration: 620, delay: index * 70, easing: 'cubic-bezier(.22, 1, .36, 1)', fill: 'backwards'});
    animation.pause();
    animations.set(target, animation);
    observer.observe(target);
   }
  };
  // Keyboard navigation must never wait for an entrance animation, nor read content that still waits for one.
  const focus = event => {
   for (const [target, animation] of animations) {
    if (target.contains(event.target)) {
     animation.cancel();
     animations.delete(target);
     seen.add(target);
    }
   }
  };
  configure();
  motion.addEventListener('change', configure);
  container.addEventListener('focusin', focus);
  return () => {
   observer.disconnect();
   cancelAnimations();
   motion.removeEventListener('change', configure);
   container.removeEventListener('focusin', focus);
  };
 }, []);
 return root;
}
