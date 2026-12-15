const c=document.getElementById("c") as HTMLCanvasElement;c.width=400;c.height=300;const g=c.getContext("2d")!;g.fillStyle="#fc6";g.beginPath();g.arc(200,150,40,0,7);g.fill();console.log("ok");
