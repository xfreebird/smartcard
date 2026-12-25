import {useEffect, useRef, useState} from 'react';

// A feature picture plays only while it is on screen. 'static' is what the server renders and what
// reduced motion keeps: the finished picture. Where motion is allowed the picture is held at its
// first frame ('ready'), runs while visible ('playing') and holds again when it leaves ('paused').
export default function useScenePlayback() {
 const ref = useRef(null);
 const [state, setState] = useState('static');
 useEffect(() => {
  const picture = ref.current;
  if (!picture || !window.IntersectionObserver) return undefined;
  const motion = window.matchMedia('(prefers-reduced-motion: reduce)');
  let observer = null;
  const configure = () => {
   observer?.disconnect();
   observer = null;
   if (motion.matches) {
    setState('static');
    return;
   }
   setState('ready');
   observer = new IntersectionObserver(entries => {
    for (const entry of entries) setState(entry.isIntersecting ? 'playing' : 'paused');
   }, {threshold: .35});
   observer.observe(picture);
  };
  configure();
  motion.addEventListener('change', configure);
  return () => {
   observer?.disconnect();
   motion.removeEventListener('change', configure);
  };
 }, []);
 return [ref, state];
}
