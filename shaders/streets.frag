#include <flutter/runtime_effect.glsl>

uniform vec2 tileSize;
uniform float night;
uniform sampler2D source;
out vec4 fragColor;

// Preserve the printed labels and street outlines of the standard OSM raster.
// Feather the colour bands so antialiased edges retain their coverage.
void main() {
  vec4 pixel = texture(source, FlutterFragCoord().xy / tileSize);
  vec3 c = pixel.rgb;
  float y = dot(c, vec3(.27,.63,.10));
  float paper = smoothstep(.951,1.,y);
  float shade = smoothstep(.30,.95,y);
  float water = smoothstep(.05,.15,c.b-c.r)*smoothstep(.025,.10,c.g-c.r);
  float park = smoothstep(.02,.10,c.g-max(c.r,c.b));
  float warm = smoothstep(.06,.19,c.r-c.b)*smoothstep(.77,.95,c.r);
  float highway = smoothstep(.09,.24,c.r-c.g)*smoothstep(.76,.92,c.r);
  float ink = 1.-smoothstep(.13,.61,y);

  vec3 day = mix(vec3(.26,.32,.39),vec3(.953,.949,.933),shade);
  day = mix(day,vec3(1.),paper);
  day = mix(day,vec3(.678,.867,.988)+(y-.8)*.7,water);
  day = mix(day,vec3(.835,.922,.788)+(y-.79)*.85,park);
  day = mix(day,vec3(1.,.906,.678)+(y-.87)*.45,warm);
  day = mix(day,vec3(1.,.77,.39)+(y-.76)*.55,highway);
  day = mix(day, vec3(.12,.18,.24)+c*.18, ink);

  vec3 dark = mix(vec3(.71,.77,.855),vec3(.090,.106,.141),shade);
  dark = mix(dark,vec3(.204,.235,.286),paper);
  dark = mix(dark,vec3(.090,.212,.318)+(y-.80)*.23,water);
  dark = mix(dark,vec3(.125,.231,.192)+(y-.8)*.32,park);
  dark = mix(dark,vec3(.392,.325,.216),warm);
  dark = mix(dark,vec3(.84,.62,.31),highway);
  dark = mix(dark,vec3(.98,.99,1.)-c*.15,1.-smoothstep(.36,.67,y));
  fragColor = vec4(clamp(mix(day,dark,night),0.,1.)*pixel.a,pixel.a);
}
